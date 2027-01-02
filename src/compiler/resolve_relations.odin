package compiler

import "core:fmt"
import "core:strings"

import parser "../parser"
import theme "../theme"

@private
resolve_relations :: proc(c: ^Compiler) {
    for rule in c.program.rules {
        for atom in rule.head {
            arity := len(atom.args)
            if rel, exists := c.program.relations[atom.op]; exists {
                if rel.arity != arity {
                    arity_mismatch_error(c, atom, rel, is_redeclaration = true)
                }
                continue
            }

            rel := Relation{name = atom.op, arity = arity}
            rel.fields = make([dynamic]string, arity, c.program.allocator)
            rel.types = make([dynamic]Type, arity, c.program.allocator)
            for &t in rel.types { t = .Any }
            c.program.relations[atom.op] = rel
        }
    }

    // A body can reference a relation defined by a later rule.
    for rule in c.program.rules {
        check_body_arities(c, rule.body)
    }
}

@private
check_body_arities :: proc(c: ^Compiler, e: Expr) {
    switch e.kind {
    case .And, .Or:
        for arg in e.args { check_body_arities(c, arg) }
    case .Atom:
        if rel, exists := c.program.relations[e.op]; exists && rel.arity != len(e.args) {
            arity_mismatch_error(c, e, rel, is_redeclaration = false)
        }
    case .Binary, .Unary, .Var, .Int, .Str, .Error:
        unreachable()
    }
}

@private
arity_mismatch_error :: proc(c: ^Compiler, atom: Expr, rel: Relation, is_redeclaration: bool) {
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
    } else {
        hint := strings.builder_make(allocator = c.program.allocator)
        strings.write_string(&hint, "Arity inferred from rules at")
        for rule in c.program.rules {
            for head in rule.head {
                pos := head.first_token.range.start
                if is_redeclaration && pos.offset >= atom.first_token.range.start.offset { break }
                if head.op == rel.name && len(head.args) == rel.arity {
                    fmt.sbprintf(&hint, " (%v:%v)", pos.row, pos.col)
                    break
                }
            }
        }
        d.hint = strings.to_string(hint)
    }
    append(&c.diagnostics, d)
}
