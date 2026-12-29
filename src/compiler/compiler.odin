package compiler

import "core:fmt"
import parser "../parser"

@private
Expr :: parser.Expr
@private
Program :: parser.Program
@private
Rule :: parser.Rule
@private
Relation :: parser.Relation

Compiler :: struct {
    program: Program,
    original_rules: [dynamic]Rule,
    next_temp_id: u16,
    debug: bool,
}

@private
Pass :: struct {
    name: string,
    run: proc(c: ^Compiler),
}

@private
passes := [?]Pass{
    {"Normalize", normalize},
    {"Type inference", infer_types},
}

compile_source :: proc(path: string, debug := false) -> (c: Compiler, ok: bool) {
    source := parser.load_source(path, context.allocator) or_return

    p := parser.init(source, context.allocator)
    program := parser.parse(&p)
    c = Compiler{program = program, next_temp_id = 1, debug = debug}
    if len(p.diagnostics) > 0 {
        for diagnostic in p.diagnostics {
            parser.render_diagnostic(source, diagnostic)
        }
        if debug {
            fmt.println("Recovered program")
            parser.print_program(program)
        }
        return c, false
    }
    for pass in passes {
        pass.run(&c)
        if c.debug {
            fmt.println(pass.name)
            parser.print_program(c.program)
        }
    }
    if !c.debug {
        parser.print_program(c.program)
    }
    return c, true
}

normalize :: proc(c: ^Compiler) {
    c.original_rules = c.program.rules
    rule_id: u16 = 1
    new_rules := make([dynamic]Rule, 0, len(c.program.rules), c.program.allocator)
    for rule in c.original_rules {
        normalized_body := normalize_expr(c, rule.body)

        head := make([dynamic]Expr, 0, len(rule.head), c.program.allocator)
        extra := make([dynamic]Expr, 0, 0, c.program.allocator)
        for atom in rule.head {
            assert( atom.kind == .Atom )
            normalized := normalize_expr(c, atom)
            append(&head, normalized.expr)
            append(&extra, ..normalized.extra[:])
        }
        body := conjoin_extra(c, &normalized_body.expr, normalized_body.extra)
        body = conjoin_extra(c, &body, extra)

        bodies: [dynamic]Expr
        if body.kind == .Or {
            bodies = body.args
        } else {
            bodies = make([dynamic]Expr, 0, 0, c.program.allocator)
            append(&bodies, body)
        }
        for alternative in bodies {
            r := Rule{id = rule_id, head = head, body = alternative, original_id = rule.id}
            append(&new_rules, r)
            rule_id += 1
        }
    }
    c.program.rules = new_rules
}

@private
Normalized_Expr :: struct {
    expr: Expr,
    extra: [dynamic]Expr
}

@private
make_normalized_expr :: proc(c: ^Compiler, expr: Expr) -> Normalized_Expr {
    extra := make([dynamic]Expr, 0, 0, c.program.allocator)
    return Normalized_Expr{expr = expr, extra = extra}
}

distribute_and_over_or :: proc(c: ^Compiler, conjunction: Expr) -> Expr {
    assert(conjunction.kind == .And)

    disjunctions := make([dynamic]Expr, 0, 0, c.program.allocator)
    terms := make([dynamic]Expr, 0, 0, c.program.allocator)
    base_term := parser.make_expr(c.program.allocator, .And, ",")
    for arg in conjunction.args {
        if arg.kind == .Or { append(&disjunctions, arg) }
        else { append(&base_term.args, arg) }
    }
    append(&terms, base_term)

    if len(disjunctions) == 0 { return conjunction }

    for disjunction in disjunctions {
        expanded_terms := make([dynamic]Expr, 0, 0, c.program.allocator)
        for alternative in disjunction.args {
            for term in terms {
                expanded_term := parser.make_expr(c.program.allocator, .And, ",")
                for conjunct in term.args {
                    append(&expanded_term.args, conjunct)
                }
                append_to_group(&expanded_term, alternative)
                append(&expanded_terms, expanded_term)
            }
        }
        terms = expanded_terms
    }

    result := parser.make_expr(c.program.allocator, .Or, ";")
    append(&result.args, ..terms[:])
    return result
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
normalize_expr :: proc(c: ^Compiler, e: Expr) -> Normalized_Expr {
    if is_normalized(e) { return Normalized_Expr{expr = e} }

    #partial switch e.kind {
    case .Or:
        result := make_normalized_expr(c, parser.make_expr(c.program.allocator, .Or, ";"))
        for arg in e.args {
            normalized := normalize_expr(c, arg)
            final := conjoin_extra(c, &normalized.expr, normalized.extra)
            append_to_group(&result.expr, final)
        }
        return result

    case .And:
        result := make_normalized_expr(c, parser.make_expr(c.program.allocator, .And, ","))
        for arg in e.args {
            normalized := normalize_expr(c, arg)
            append_to_group(&result.expr, normalized.expr)
            append(&result.expr.args, ..normalized.extra[:])
        }
        assert(len(result.extra) == 0)
        dnf := distribute_and_over_or(c, result.expr)
        return make_normalized_expr(c, dnf)

    case .Atom:
        if e.op == "=" {
            assert(len(e.args) == 2)
            lhs, rhs := e.args[0], e.args[1]
            if lhs.kind == .Binary || lhs.kind == .Unary {
                lhs, rhs = rhs, lhs
            }

            if lhs.kind == .Var && (rhs.kind == .Binary || rhs.kind == .Unary) {
                atom := parser.make_expr(c.program.allocator, .Atom, rhs.op)
                append(&atom.args, ..rhs.args[:])
                append(&atom.args, lhs)
                return normalize_expr(c, atom)
            }
        }

        result := make_normalized_expr(c, parser.make_expr(c.program.allocator, .Atom, e.op))
        for arg in e.args {
            normalized := normalize_expr(c, arg)
            append(&result.expr.args, normalized.expr)
            append(&result.extra, ..normalized.extra[:])
        }
        return result

    case .Binary, .Unary:
        result := make_normalized_expr(c, Expr{})
        e2 := parser.make_expr(c.program.allocator, .Atom, e.op)
        for arg in e.args {
            normalized := normalize_expr(c, arg)
            append(&e2.args, normalized.expr)
            append(&result.extra, ..normalized.extra[:])
        }
        result.expr = Expr{kind = .Var, op = fmt.tprintf("$%v", c.next_temp_id)}
        c.next_temp_id += 1
        append(&e2.args, result.expr)
        append(&result.extra, e2)
        return result

    case :
        panic("Unexpected")
    }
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
        e2 := parser.make_expr(c.program.allocator, .And, ",", e^)
        append(&e2.args, ..extra[:])
        return e2

    case :
        panic("Unexpected")
    }
}

@private
args_normalized :: proc(e: Expr) -> bool {
    for arg in e.args {
        if !is_normalized(arg) { return false }
    }
    return true
}

@private
is_normalized :: proc(e: Expr) -> bool {
    #partial switch e.kind {
    case .And, .Or:
        return false
    case .Var, .Int, .Str:
        return true
    case .Atom:
        return args_normalized(e)
    case .Binary, .Unary:
        return false
    }
    unreachable()
}
