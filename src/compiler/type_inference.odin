package compiler

import "core:fmt"

import parser "../parser"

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
        expr_types := make(map[Type_Key]string)
        defer delete(expr_types)
        for atom in rule.head {
            assert(atom.kind == .Atom)
            visit_expr(c, atom, &expr_types)
        }
        visit_expr(c, rule.body, &expr_types)
        for atom in rule.head {
            rel := Relation{name = atom.op, arity = len(atom.args)}
            for arg in atom.args {
                append(&rel.fields, "")
                append(&rel.types, expr_types[type_key(arg)])
            }
            update_relation(c, rel)
        }
    }
}

@private
update_relation :: proc(c: ^Compiler, rel: Relation) {
    prev, ok := c.program.relations[rel.name]
    if !ok {
        c.program.relations[rel.name] = rel
        return
    }
    if prev.arity != rel.arity {
        panic("Arity error")
    }
    assert(rel.arity == len(rel.fields) && rel.arity == len(rel.types))
    for i in 0..<rel.arity {
        if rel.fields[i] == "" && prev.fields[i] != "" {
            rel.fields[i] = prev.fields[i]
        }
        rel.types[i] = merge_types(rel.types[i], prev.types[i])
    }
    c.program.relations[rel.name] = rel
}

@private
visit_expr :: proc(c: ^Compiler, e: Expr, expr_types: ^map[Type_Key]string) {
    #partial switch e.kind {
    case .And, .Or:
        for arg in e.args {
            visit_expr(c, arg, expr_types)
        }
    case .Atom:
        for arg in e.args {
            visit_expr(c, arg, expr_types)
        }
        if is_builtin_arithmetic(e.op) {
            t0, ok0 := expr_types[type_key(e.args[0])]
            t1, ok1 := expr_types[type_key(e.args[1])]
            t2, ok2 := expr_types[type_key(e.args[2])]
            assert(ok0 && ok1 && ok2 && e.args[2].kind == .Var)
            expr_types[type_key(e.args[2])] = merge_types(t0, t1, t2)

        } else if is_builtin_equality(e.op) {
            t0, ok0 := expr_types[type_key(e.args[0])]
            t1, ok1 := expr_types[type_key(e.args[1])]
            assert(ok0 && ok1)
            t2 := merge_types(t0, t1)
            expr_types[type_key(e.args[0])] = t2
            expr_types[type_key(e.args[1])] = t2

        } else if !is_builtin_true_false(e.op) {
            rel, ok := c.program.relations[e.op]
            if !ok {
                rel.name = e.op
                rel.arity = len(e.args)
                for arg in e.args {
                    append(&rel.fields, "")
                    append(&rel.types, expr_types[type_key(arg)])
                }
                update_relation(c, rel)
            } else {
                for arg, i in e.args {
                    expr_types[type_key(arg)] = rel.types[i]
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
merge_types :: proc {
    merge_two_types,
    merge_three_types,
}

@private
merge_two_types :: proc(t0, t1: string) -> string {
    if t0 == t1 { return t0 }
    if t0 == TYPE_ANY && t1 != TYPE_ANY { return t1 }
    if t0 != TYPE_ANY && t1 == TYPE_ANY { return t0 }
    fmt.println(t0, t1)
    panic("???")
}

@private
merge_three_types :: proc(t0, t1, t2: string) -> string {
    if t0 == t1 { return t0 }
    if t0 == TYPE_ANY && t1 != TYPE_ANY { return t1 }
    if t0 != TYPE_ANY && t1 == TYPE_ANY { return t0 }
    return t2
}

// TODO: missing more
@private
is_builtin :: proc(op: string) -> bool {
    return is_builtin_arithmetic(op) || is_builtin_equality(op)
}

// TODO: missing more
@private
is_builtin_arithmetic :: proc(op: string) -> bool {
    return op == "+" || op == "-" || op == "*" || op == "/"
}

@private
is_builtin_equality :: proc(op: string) -> bool {
    return op == "="
}

@private
is_builtin_true_false :: proc(op: string) -> bool {
    return op == "$true" || op == "$false"
}

@private
type_key :: proc(e: Expr) -> Type_Key {
    return {e.kind, e.op}
}
