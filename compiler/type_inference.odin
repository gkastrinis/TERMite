package compiler

import "core:fmt"
import parser "../parser"

t_Any :: "Any"
t_Int :: "Int"
t_Str :: "Str"

// NOTE: should run after normalization. Verify it? Require it?
// Expr should only be And/Or/Atom/Literal/Var
infer_types :: proc(program: ^Program) {
    for rule in program.rules {
        expr2type := make(map[Type_Key]string)
        defer delete(expr2type)
        for atom in rule.head {
            assert(atom.kind == .Atom)
            visit_expr(program, atom, &expr2type)

        }
        visit_expr(program, rule.body, &expr2type)

        for atom in rule.head {
            rel := Relation{name=atom.op, arity=u8(len(atom.args))}
            for arg in atom.args {
                append(&rel.fields, "")
                append(&rel.types, expr2type[type_key(arg)])
            }
            update_relation(program, rel)
        }
    }
}

@private
update_relation :: proc(program: ^Program, rel: Relation) {
    prev, ok := program.relations[rel.name]
    if !ok {
        program.relations[rel.name] = rel
        return
    }
    if prev.arity != rel.arity {
        panic("Arity error")
    }
    assert(rel.arity == u8(len(rel.fields)) && rel.arity == u8(len(rel.types)))
    for i in 0..<rel.arity {
        if rel.fields[i] == "" && prev.fields[i] != "" {
            rel.fields[i] = prev.fields[i]
        }
        rel.types[i] = merge_types(rel.types[i], prev.types[i])
    }
    program.relations[rel.name] = rel
}

@private
visit_expr :: proc(program: ^Program, e: Expr, expr2type: ^map[Type_Key]string) {
    #partial switch e.kind {
    case .And, .Or:
        for arg in e.args {
            visit_expr(program, arg, expr2type)
        }
    case .Atom:
        for arg, i in e.args {
            visit_expr(program, arg, expr2type)
        }
        if is_builtin_arithmetic(e.op) {
            t0, ok0 := expr2type[type_key(e.args[0])]
            t1, ok1 := expr2type[type_key(e.args[1])]
            t2, ok2 := expr2type[type_key(e.args[2])]
            assert(ok0 && ok1 && ok2 && e.args[2].kind == .Var)
            expr2type[type_key(e.args[2])] = merge_types(t0, t1, t2)

        } else if is_builtin_eq(e.op) {
            t0, ok0 := expr2type[type_key(e.args[0])]
            t1, ok1 := expr2type[type_key(e.args[1])]
            assert(ok0 && ok1)
            t2 := merge_types(t0, t1)
            expr2type[type_key(e.args[0])] = t2
            expr2type[type_key(e.args[1])] = t2

        } else if !is_builtin_true_false(e.op) {
            rel, ok := program.relations[e.op]
            if !ok {
                rel.name = e.op
                rel.arity = u8(len(e.args))
                for arg, i in e.args {
                    append(&rel.fields, "")
                    append(&rel.types, expr2type[type_key(arg)])
                }
                update_relation(program, rel)
            } else {
                for arg, i in e.args {
                    expr2type[type_key(arg)] = rel.types[i]
                }
            }
        }
    case .Int:
        expr2type[type_key(e)] = t_Int
    case .Str:
        expr2type[type_key(e)] = t_Str
    case .Var:
        t, ok := expr2type[type_key(e)]
        if !ok { expr2type[type_key(e)] = t_Any }
    case:
        panic("Unexpected Expression kind")
    }
}

@private
merge_types :: proc {
    merge_types2,
    merge_types3,
}

@private
merge_types2 :: proc(t0, t1: string) -> string {
    if t0 == t1 { return t0 }
    if t0 == "Any" && t1 != "Any" { return t1 }
    if t0 != "Any" && t1 == "Any" { return t0 }
    fmt.println(t0, t1)
    panic("???")
}

@private
merge_types3 :: proc(t0, t1, t2: string) -> string {
    if t0 == t1 { return t0 }
    if t0 == "Any" && t1 != "Any" { return t1 }
    if t0 != "Any" && t1 == "Any" { return t0 }
    return t2
}

// TODO: missing more
is_builtin :: proc(op: string) -> bool {
    return is_builtin_arithmetic(op) || is_builtin_eq(op)
}

// TODO: missing more
is_builtin_arithmetic :: proc(op: string) -> bool {
    return op == "+" || op == "-" || op == "*" || op == "/"
}

is_builtin_eq :: proc(op: string) -> bool {
    return op == "="
}

is_builtin_true_false :: proc(op: string) -> bool {
    return op == "$true" || op == "$false"
}

@private
Type_Key :: struct {
    kind: parser.Expr_Kind,
    op: string,
}

@private
type_key :: proc(e: Expr) -> Type_Key {
    return {e.kind, e.op}
}

