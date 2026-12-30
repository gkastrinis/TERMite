package compiler

import "core:fmt"

import parser "../parser"

@private
Normalized_Expr :: struct {
    expr: Expr,
    extra: [dynamic]Expr,
}

normalize :: proc(c: ^Compiler) {
    c.original_rules = c.program.rules
    rule_id := 1
    new_rules := make([dynamic]Rule, 0, len(c.program.rules), c.program.allocator)
    for rule in c.original_rules {
        normalized_body := normalize_expr(c, rule.body)
        if len(c.diagnostics) > 0 { return }

        head := make([dynamic]Expr, 0, len(rule.head), c.program.allocator)
        extra := make([dynamic]Expr, 0, 0, c.program.allocator)
        for atom in rule.head {
            assert(atom.kind == .Atom)
            normalized := normalize_expr(c, atom)
            append(&head, normalized.expr)
            append(&extra, ..normalized.extra[:])
        }
        body := conjoin_extra(c, &normalized_body.expr, normalized_body.extra)
        body = conjoin_extra(c, &body, extra)

        single := [1]Expr{body}
        bodies := single[:]
        if body.kind == .Or {
            bodies = body.args[:]
        }
        for alternative in bodies {
            r := Rule{id = rule_id, head = head, body = alternative, original_id = rule.id}
            append(&new_rules, r)
            rule_id += 1
        }
    }
    c.program.rules = new_rules
    for rule in c.program.rules {
        if !is_normalized_rule(rule) {
            panic(fmt.tprintf(
                "Internal compiler error: normalization produced invalid rule %d (source rule %d). Please report this bug.",
                rule.id, rule.original_id,
            ))
        }
    }
}

@private
is_normalized_rule :: proc(rule: Rule) -> bool {
    for atom in rule.head {
        if !is_normalized_atom(atom) { return false }
    }
    if rule.body.kind != .And { return is_normalized_atom(rule.body) }
    for atom in rule.body.args {
        if !is_normalized_atom(atom) { return false }
    }
    return true
}

@private
with_origin :: proc(expr, origin: Expr) -> Expr {
    result := expr
    result.first_token = origin.first_token
    result.last_token = origin.last_token
    return result
}

@private
normalize_expr :: proc(c: ^Compiler, e: Expr) -> Normalized_Expr {
    #partial switch e.kind {
    case .Var, .Int, .Str:
        return Normalized_Expr{expr = e}

    case .Or:
        result := make_normalized_expr(c, with_origin(parser.make_expr(c.program.allocator, .Or, ";"), e))
        for arg in e.args {
            normalized := normalize_expr(c, arg)
            final := conjoin_extra(c, &normalized.expr, normalized.extra)
            append_to_group(&result.expr, final)
        }
        return result

    case .And:
        result := make_normalized_expr(c, with_origin(parser.make_expr(c.program.allocator, .And, ","), e))
        has_disjunction := false
        for arg in e.args {
            normalized := normalize_expr(c, arg)
            if normalized.expr.kind == .Or { has_disjunction = true }
            append_to_group(&result.expr, normalized.expr)
            append(&result.expr.args, ..normalized.extra[:])
        }
        assert(len(result.extra) == 0)
        if !has_disjunction { return result }
        dnf := distribute_and_over_or(c, result.expr)
        return make_normalized_expr(c, dnf)

    case .Atom:
        if is_normalized_atom(e) { return Normalized_Expr{expr = e} }

        if e.op == "=" {
            assert(len(e.args) == 2)
            lhs, rhs := e.args[0], e.args[1]
            if lhs.kind == .Binary || lhs.kind == .Unary {
                lhs, rhs = rhs, lhs
            }

            if lhs.kind == .Var && (rhs.kind == .Binary || rhs.kind == .Unary) {
                atom := with_origin(parser.make_expr(c.program.allocator, .Atom, rhs.op), rhs)
                append(&atom.args, ..rhs.args[:])
                append(&atom.args, lhs)
                return normalize_expr(c, atom)
            }
        }

        result := make_normalized_expr(c, with_origin(parser.make_expr(c.program.allocator, .Atom, e.op), e))
        for arg in e.args {
            normalized := normalize_expr(c, arg)
            append(&result.expr.args, normalized.expr)
            append(&result.extra, ..normalized.extra[:])
        }
        return result

    case .Binary, .Unary:
        result := make_normalized_expr(c, Expr{})
        atom := with_origin(parser.make_expr(c.program.allocator, .Atom, e.op), e)
        for arg in e.args {
            normalized := normalize_expr(c, arg)
            append(&atom.args, normalized.expr)
            append(&result.extra, ..normalized.extra[:])
        }
        name := fmt.aprintf("$%v", c.next_temp_id, allocator = c.program.allocator)
        result.expr = with_origin(Expr{kind = .Var, op = name}, e)
        c.next_temp_id += 1
        append(&atom.args, result.expr)
        append(&result.extra, atom)
        return result

    case:
        panic("Unexpected")
    }
}

// We intentionally expand the full Cartesian product, even when it grows
// exponentially, so each resulting rule has a single conjunctive body.
@private
distribute_and_over_or :: proc(c: ^Compiler, conjunction: Expr) -> Expr {
    assert(conjunction.kind == .And)

    disjunctions := make([dynamic]Expr, 0, 0, c.program.allocator)
    base_term := with_origin(parser.make_expr(c.program.allocator, .And, ","), conjunction)
    total := 1
    for arg in conjunction.args {
        if arg.kind == .Or {
            n := len(arg.args)
            if n == 0 { return arg } // Propagate an earlier expansion error.
            if total > max(int) / size_of(Expr) / n {
                append(&c.diagnostics, parser.Diagnostic{
                    kind = .Compile,
                    message = "Too many combinations of disjunctions to normalize this rule",
                    primary = conjunction.first_token.range,
                })
                return with_origin(parser.make_expr(c.program.allocator, .Or, ";"), conjunction)
            }
            total *= n
            append(&disjunctions, arg)
        } else {
            append(&base_term.args, arg)
        }
    }

    result := with_origin(parser.make_expr(c.program.allocator, .Or, ";"), conjunction)
    result.args = make([dynamic]Expr, 0, total, c.program.allocator)
    selected := make([]^Expr, len(disjunctions), context.temp_allocator)
    defer delete(selected, context.temp_allocator)
    for i in 0..<total {
        // The first disjunction varies fastest, preserving rule order.
        index := i
        capacity := len(base_term.args)
        for disjunction, j in disjunctions {
            n := len(disjunction.args)
            choice := &disjunction.args[index % n]
            index /= n
            selected[j] = choice
            capacity += choice.kind == .And ? len(choice.args) : 1
        }

        term := with_origin(parser.make_expr(c.program.allocator, .And, ","), conjunction)
        term.args = make([dynamic]Expr, 0, capacity, c.program.allocator)
        append(&term.args, ..base_term.args[:])
        for choice in selected { append_to_group(&term, choice^) }
        append(&result.args, term)
    }
    return result
}

@private
conjoin_extra :: proc(c: ^Compiler, e: ^Expr, extra: [dynamic]Expr) -> Expr {
    if len(extra) == 0 { return e^ }

    #partial switch e.kind {
    case .And:
        append(&e.args, ..extra[:])
        return e^

    case .Or:
        for &arg in e.args {
            arg = conjoin_extra(c, &arg, extra)
        }
        return e^

    case .Atom:
        conjunction := with_origin(parser.make_expr(c.program.allocator, .And, ",", e^), e^)
        append(&conjunction.args, ..extra[:])
        return conjunction

    case:
        panic("Unexpected")
    }
}

@private
append_to_group :: proc(group: ^Expr, child: Expr) {
    assert(group.kind == .And || group.kind == .Or)
    if child.kind == group.kind {
        append(&group.args, ..child.args[:])
    } else {
        append(&group.args, child)
    }
}

@private
make_normalized_expr :: proc(c: ^Compiler, expr: Expr) -> Normalized_Expr {
    extra := make([dynamic]Expr, 0, 0, c.program.allocator)
    return Normalized_Expr{expr = expr, extra = extra}
}

@private
is_normalized_atom :: proc(e: Expr) -> bool {
    if e.kind != .Atom { return false }
    for arg in e.args {
        if arg.kind != .Var && arg.kind != .Int && arg.kind != .Str { return false }
    }
    return true
}
