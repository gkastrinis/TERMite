package compiler

import "core:fmt"
import parser "../parser"

normalize :: proc(program: ^parser.Program) {
    new_rules := make([dynamic]parser.Rule, 0, len(program.rules), program.allocator)
    for rule in program.rules {
        normalized_body := normalize_expr(program, rule.body)

        head := make([dynamic]parser.Expr, 0, len(rule.head), program.allocator)
        extra := make([dynamic]parser.Expr, 0, 0, program.allocator)
        for atom in rule.head {
            assert( atom.kind == .Atom )
            normalized := normalize_expr(program, atom)
            append(&head, normalized.expr)
            append(&extra, ..normalized.extra[:])
        }

        body := merge_normalized(program, &normalized_body.expr, normalized_body.extra)
        body = merge_normalized(program, &body, extra)
        append(&new_rules, parser.Rule{id = rule.id, head = head, body = body})
    }
    program.rules = new_rules
}

infer_types :: proc(program: ^parser.Program) {
    for _, rel in program.relations {
        parser.print_relation(rel)
    }
}

@private
Normalized_Expr :: struct {
    expr: parser.Expr,
    extra: [dynamic]parser.Expr
}

@private
make_normalized_expr :: proc(program: ^parser.Program, expr: parser.Expr) -> Normalized_Expr {
    extra := make([dynamic]parser.Expr, 0, 0, program.allocator)
    return Normalized_Expr{expr = expr, extra = extra}
}

@private
normalize_expr :: proc(program: ^parser.Program, e: parser.Expr) -> Normalized_Expr {
    if is_normalized(e) { return Normalized_Expr{expr = e} }

    #partial switch e.kind {
    case .Or:
        result := make_normalized_expr(program, expr = parser.make_expr(program.allocator, .Or, ";"))
        for arg in e.args {
            normalized := normalize_expr(program, arg)
            final := merge_normalized(program, &normalized.expr, normalized.extra)
            append(&result.expr.args, final)
        }
        return result

    case .And:
        result := make_normalized_expr(program, expr = parser.make_expr(program.allocator, .And, ","))
        for arg in e.args {
            normalized := normalize_expr(program, arg)
            append(&result.expr.args, normalized.expr)
            append(&result.expr.args, ..normalized.extra[:])
        }
        return result

    case .Atom:
        result := make_normalized_expr(program, expr = parser.make_expr(program.allocator, .Atom, e.op))
        for arg in e.args {
            normalized := normalize_expr(program, arg)
            append(&result.expr.args, normalized.expr)
            append(&result.extra, ..normalized.extra[:])
        }
        return result

    case .Binary, .Unary:
        result := make_normalized_expr(program, expr = parser.Expr{})
        e2 := parser.make_expr(program.allocator, .Atom, e.op)
        for arg in e.args {
            normalized := normalize_expr(program, arg)
            append(&e2.args, normalized.expr)
            append(&result.extra, ..normalized.extra[:])
        }
        result.expr = parser.Expr{kind = .Var, op = fmt.tprintf("$%v", program.next_temp_id)}
        program.next_temp_id += 1
        append(&e2.args, result.expr)
        append(&result.extra, e2)
        return result

    case :
        panic("Unexpected")
    }
}

@private
merge_normalized :: proc(program: ^parser.Program, e: ^parser.Expr, extra: [dynamic]parser.Expr) -> parser.Expr {
    if len(extra) == 0 { return e^ }

    #partial switch e.kind {
    case .And:
        append(&e.args, ..extra[:])
        return e^

    case .Atom, .Or:
        e2 := parser.make_expr1(program.allocator, .And, ",", e^)
        append(&e2.args, ..extra[:])
        return e2

    case :
        panic("Unexpected")
    }
}

@private
is_normalized :: proc(e: parser.Expr) -> bool {
    #partial switch e.kind {
    case .Var, .Int, .Str:
        return true
    case .Atom, .And, .Or:
        for arg in e.args {
            if !is_normalized(arg) { return false }
        }
        return true
    case .Binary, .Unary:
        return false
    }
    unreachable()
}
