package compiler

import "core:fmt"

import parser "../parser"
import theme "../theme"

// Check expression contexts before normalization introduces temporary variables.
validate :: proc(c: ^Compiler) {
    for rule in c.program.rules {
        for atom in rule.head {
            assert(atom.kind == .Atom)
            validate_logical_expr(c, atom)
        }
        validate_logical_expr(c, rule.body)
    }
}

@private
validate_logical_expr :: proc(c: ^Compiler, e: Expr) {
    switch e.kind {
    case .And, .Or:
        for arg in e.args { validate_logical_expr(c, arg) }
    case .Atom:
        for arg in e.args { validate_value_expr(c, arg) }
    case .Binary, .Unary:
        report_invalid_context(c, e, "logical expression", "arithmetic expression", article = "an")
    case .Var, .Int, .Str:
        report_invalid_context(c, e, "logical expression", "value")
    case .Error:
        unreachable()
    }
}

@private
validate_value_expr :: proc(c: ^Compiler, e: Expr) {
    switch e.kind {
    case .Var, .Int, .Str:
        return
    case .Binary, .Unary:
        for arg in e.args { validate_value_expr(c, arg) }
    case .And, .Or, .Atom:
        report_invalid_context(c, e, "value", "logical expression")
    case .Error:
        unreachable()
    }
}

@private
report_invalid_context :: proc(c: ^Compiler, e: Expr, expected, found: string, article := "a") {
    message := fmt.aprintf(
        "Expected a %s%s%s, found %s %s%s%s",
        theme.EXPECTED, expected, theme.RESET, article, theme.ERROR, found, theme.RESET,
        allocator = c.program.allocator,
    )
    span := e.first_token.range
    if span.start.row == e.last_token.range.stop.row {
        span.stop = e.last_token.range.stop
    }
    append(&c.diagnostics, parser.Diagnostic{kind = .Compile, message = message, primary = span})
}
