package test_utils

import "core:fmt"
import "core:strings"
import parser "../parser"

to_string :: proc(p: ^parser.Parser, e: parser.Expr) -> string {
    switch e.kind {
    case .Error:
        return "<error>"
    case parser.Expr_Kind.Int, parser.Expr_Kind.Str, parser.Expr_Kind.Var:
        return fmt.tprintf("%v", e.op)
    case parser.Expr_Kind.Unary:
        assert( len(e.args) == 1 )
        return fmt.tprintf("-%v", to_string(p, e.args[0]))
    case parser.Expr_Kind.Binary:
        assert( len(e.args) == 2 )
        a := to_string(p, e.args[0])
        b := to_string(p, e.args[1])
        return fmt.tprintf("(%v %v %v)", a, e.op, b)
    case parser.Expr_Kind.Or, parser.Expr_Kind.And:
        builder := strings.builder_make(allocator = p.allocator)
        strings.write_byte(&builder, '(')
        for arg, i in e.args {
            if i > 0 { strings.write_string(&builder, fmt.tprintf(" %v ", e.op)) }
            strings.write_string(&builder, to_string(p, arg))
        }
        strings.write_byte(&builder, ')')
        return strings.to_string(builder)
    case parser.Expr_Kind.Atom:
        builder := strings.builder_make(allocator = p.allocator)
        strings.write_string(&builder, e.op)
        strings.write_byte(&builder, '(')
        for arg, i in e.args {
            if i > 0 { strings.write_string(&builder, ", ") }
            strings.write_string(&builder, to_string(p, arg))
        }
        strings.write_byte(&builder, ')')
        return strings.to_string(builder)
    }
    unreachable()
}
