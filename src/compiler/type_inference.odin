package compiler

import "core:fmt"
import "core:slice"

import parser "../parser"
import theme "../theme"

@private
TYPE_ANY :: "Any"
@private
TYPE_INT :: "Int"
@private
TYPE_STR :: "Str"

@private
Type_Key :: struct {
    kind: parser.Expr_Kind,
    op: string,
}

// Runs after normalization.
@private
infer_types :: proc(c: ^Compiler) {
    for rule in c.program.rules {
        before := len(c.diagnostics)
        expr_types := make(map[Type_Key]string)
        defer delete(expr_types)
        for atom in rule.head {
            assert(atom.kind == .Atom)
            visit_expr(c, atom, &expr_types, is_head = true)
        }
        visit_expr(c, rule.body, &expr_types)
        if len(c.diagnostics) > before { continue }
        for atom in rule.head {
            rel := Relation{name = atom.op, arity = len(atom.args)}
            for arg in atom.args {
                append(&rel.fields, "")
                append(&rel.types, expr_types[type_key(arg)])
            }
            update_relation(c, rel, atom)
        }
    }
}

@private
update_relation :: proc(c: ^Compiler, incoming: Relation, atom: Expr) {
    rel := incoming
    prev, ok := c.program.relations[rel.name]
    if !ok {
        c.program.relations[rel.name] = rel
        return
    }
    if prev.arity != rel.arity {
        report_arity_mismatch(c, atom, prev, is_redeclaration = true)
        return
    }
    rel.declared_at = prev.declared_at
    assert(rel.arity == len(rel.fields) && rel.arity == len(rel.types))
    for i in 0..<rel.arity {
        if rel.fields[i] == "" && prev.fields[i] != "" {
            rel.fields[i] = prev.fields[i]
        }

        prev_t, next_t := prev.types[i], rel.types[i]
        if mismatched(prev_t, next_t) {
            report_type_mismatch(c, atom.args[i], prev, i, next_t)
            rel.types[i] = prev_t
            continue
        }
        rel.types[i] = merge_types(rel.types[i], prev.types[i])
    }
    c.program.relations[rel.name] = rel
}

@private
visit_expr :: proc(c: ^Compiler, e: Expr, expr_types: ^map[Type_Key]string, is_head := false) {
    #partial switch e.kind {
    case .And, .Or:
        for arg in e.args {
            visit_expr(c, arg, expr_types)
        }
    case .Atom:
        for arg in e.args {
            visit_expr(c, arg, expr_types)
        }
        if slice.contains([]string{"+", "-", "*", "/", "%", "^"}, e.op) {
            t0, ok0 := expr_types[type_key(e.args[0])]
            t1, ok1 := expr_types[type_key(e.args[1])]
            t2, ok2 := expr_types[type_key(e.args[2])]
            assert(ok0 && ok1 && ok2 && e.args[2].kind == .Var)
            expr_types[type_key(e.args[2])] = merge_types(t0, t1, t2)

        } else if e.op == "--" {
            assert(len(e.args) == 2 && e.args[1].kind == .Var)
            for arg in e.args {
                actual, ok := expr_types[type_key(arg)]
                assert(ok)
                if mismatched(TYPE_INT, actual) {
                    append(&c.diagnostics, parser.Diagnostic{
                        kind = .Compile,
                        message = fmt.aprintf(
                            "Unary minus requires " + theme.EXPECTED + "%s" +
                                theme.RESET + ", got " + theme.ERROR + "%s" + theme.RESET,
                            TYPE_INT, actual, allocator = c.program.allocator,
                        ),
                        primary = arg.first_token.range,
                    })
                    return
                }
            }
            for arg in e.args {
                expr_types[type_key(arg)] = TYPE_INT
            }

        } else if slice.contains([]string{"=", "!=", "<", "<=", ">", ">="}, e.op) {
            t0, ok0 := expr_types[type_key(e.args[0])]
            t1, ok1 := expr_types[type_key(e.args[1])]
            assert(ok0 && ok1)
            if mismatched(t0, t1) {
                kind := e.op == "=" ? "Equality" : "Comparison"
                append(&c.diagnostics, parser.Diagnostic{
                    kind = .Compile,
                    message = fmt.aprintf(
                        "%s requires matching types, got " + theme.EXPECTED + "%s" +
                            theme.RESET + " and " + theme.ERROR + "%s" + theme.RESET,
                        kind, t0, t1, allocator = c.program.allocator,
                    ),
                    primary = e.args[1].first_token.range,
                })
                return
            }
            t2 := merge_types(t0, t1)
            expr_types[type_key(e.args[0])] = t2
            expr_types[type_key(e.args[1])] = t2

        } else if !slice.contains([]string{"$true", "$false"}, e.op) {
            rel, exists := c.program.relations[e.op]
            if !exists {
                rel.name = e.op
                rel.arity = len(e.args)
                for arg in e.args {
                    append(&rel.fields, "")
                    append(&rel.types, expr_types[type_key(arg)])
                }
                update_relation(c, rel, e)
            } else {
                if rel.arity != len(e.args) {
                    // update_relation reports mismatched rule heads.
                    if !is_head {
                        report_arity_mismatch(c, e, rel, is_redeclaration = false)
                    }
                    return
                }
                for arg, i in e.args {
                    key := type_key(arg)
                    prev_t, ok := expr_types[key]
                    assert(ok)
                    next_t := rel.types[i]
                    if mismatched(prev_t, next_t) {
                        report_type_mismatch(c, arg, rel, i, prev_t)
                    } else {
                        expr_types[key] = merge_types(prev_t, next_t)
                    }
                }
            }
        }
    case .Int:
        expr_types[type_key(e)] = TYPE_INT
    case .Str:
        expr_types[type_key(e)] = TYPE_STR
    case .Var:
        _, ok := expr_types[type_key(e)]
        if !ok { expr_types[type_key(e)] = TYPE_ANY }
    case:
        panic("Unexpected Expression kind")
    }
}

@private
mismatched :: proc(prev_t, next_t: string) -> bool {
    return prev_t != TYPE_ANY && next_t != TYPE_ANY && prev_t != next_t
}

@private
report_arity_mismatch :: proc(c: ^Compiler, atom: Expr, rel: Relation, is_redeclaration: bool) {
    d := parser.Diagnostic{
        kind = .Compile,
        message = fmt.aprintf(
            "Relation '%s' expects " + theme.EXPECTED + "%d" + theme.RESET +
                " arguments, got " + theme.ERROR + "%d" + theme.RESET,
            atom.op, rel.arity, len(atom.args), allocator = c.program.allocator,
        ),
        primary = atom.first_token.range,
    }
    if rel.declared_at.row > 0 {
        hint_label := is_redeclaration ? "Previously declared at" : "Declared at"
        d.hint = fmt.aprintf(
            "%s (%v:%v)", hint_label,
            rel.declared_at.row, rel.declared_at.col, allocator = c.program.allocator,
        )
    }
    append(&c.diagnostics, d)
}

@private
report_type_mismatch :: proc(c: ^Compiler, arg: Expr, rel: Relation, i: int, prev_t: string) {
    d := parser.Diagnostic{
        kind = .Compile,
        message = fmt.aprintf(
            "Relation '%s' expects argument %d to be " + theme.EXPECTED + "%s" + theme.RESET +
                ", got " + theme.ERROR + "%s" + theme.RESET,
            rel.name, i+1, t_desc(rel.types[i]), t_desc(prev_t), allocator = c.program.allocator,
        ),
        primary = arg.first_token.range,
    }
    if rel.declared_at.row > 0 {
        d.hint = fmt.aprintf(
            "Declared at (%v:%v)",
            rel.declared_at.row, rel.declared_at.col, allocator = c.program.allocator,
        )
    }
    append(&c.diagnostics, d)
}

@private
t_desc :: proc(t: string) -> string {
    switch t {
    case TYPE_INT: return "an integer"
    case TYPE_STR: return "a string"
    case: return "anything"
    }
}

@private
merge_types :: proc {
    merge_two_types,
    merge_three_types,
}

@private
merge_two_types :: proc(t0, t1: string) -> string {
    if t0 == t1 { return t0 }
    if t0 == TYPE_ANY && t1 != TYPE_ANY { return t1 }
    if t0 != TYPE_ANY && t1 == TYPE_ANY { return t0 }
    panic("Cannot merge incompatible types")
}

@private
merge_three_types :: proc(t0, t1, t2: string) -> string {
    if t0 == t1 { return t0 }
    if t0 == TYPE_ANY && t1 != TYPE_ANY { return t1 }
    if t0 != TYPE_ANY && t1 == TYPE_ANY { return t0 }
    return t2
}

@private
type_key :: proc(e: Expr) -> Type_Key {
    return {e.kind, e.op}
}
