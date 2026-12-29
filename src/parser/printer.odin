package parser

import "core:fmt"
import "core:mem"
import "core:strings"

import theme "../theme"

Paren_Color :: enum {
    White, Green, Magenta, Grey, Yellow, Cyan,
}

print_program :: proc(program: Program) {
    for _, rel in program.relations {
        print_relation(rel)
    }
    fmt.println()
    for rule in program.rules {
        print_rule(rule)
    }
}

// Returns a single-line expression with explicit grouping, allocated with allocator.
expr_to_string :: proc(e: Expr, allocator: mem.Allocator) -> string {
    buf := strings.builder_make(allocator = allocator)
    write_compact_expr(&buf, e)
    return strings.to_string(buf)
}

print_expr :: proc(e: Expr, color: Paren_Color = .White, indent: int = 0) {
    buf: strings.Builder
    defer strings.builder_destroy(&buf)
    write_expr(&buf, e, color, indent)
    fmt.print(strings.to_string(buf))
}

@private
print_relation :: proc(rel: Relation) {
    fmt.printf("%v%v%v/%v%v(", theme.DEBUG_META, rel.name, theme.RESET, rel.arity, theme.LOCATION)
    for field, i in rel.fields {
        if i > 0 { fmt.printf("%v, ", theme.LOCATION) }
        fmt.printf("%v%v%v:%v", theme.DEBUG_OP, field, theme.LOCATION, rel.types[i])
    }
    fmt.printf("%v)%v\n", theme.LOCATION, theme.RESET)
}

@private
print_rule :: proc(rule: Rule) {
    buf: strings.Builder
    defer strings.builder_destroy(&buf)
    if !(rule.body.kind == .Atom && rule.body.op == "$true") {
        write_expr(&buf, rule.body)
    }
    for atom in rule.head {
        if len(strings.to_string(buf)) > 0 { fmt.sbprintln(&buf) }
        fmt.sbprintf(&buf, "%v--> %v", theme.RULE_ARROW, theme.RESET)
        write_expr(&buf, atom)
    }

    label := rule.original_id != 0 ? fmt.aprintf("#%v (#%v)", rule.id, rule.original_id) : fmt.aprintf("#%v", rule.id)
    defer delete(label)
    theme.print_box(label, strings.to_string(buf), theme.RULE_ID)
}

@private
write_compact_expr :: proc(buf: ^strings.Builder, e: Expr) {
    switch e.kind {
    case .Error:
        strings.write_string(buf, "<error>")
    case .Int, .Str, .Var:
        strings.write_string(buf, e.op)
    case .Unary:
        assert(len(e.args) == 1)
        strings.write_byte(buf, '-')
        write_compact_expr(buf, e.args[0])
    case .Binary, .Or, .And, .Atom:
        if e.kind == .Binary { assert(len(e.args) == 2) }
        if e.kind == .Atom { strings.write_string(buf, e.op) }
        strings.write_byte(buf, '(')
        for arg, i in e.args {
            if i > 0 {
                if e.kind == .Atom {
                    strings.write_string(buf, ", ")
                } else {
                    strings.write_byte(buf, ' ')
                    strings.write_string(buf, e.op)
                    strings.write_byte(buf, ' ')
                }
            }
            write_compact_expr(buf, arg)
        }
        strings.write_byte(buf, ')')
    }
}

@private
write_expr :: proc(buf: ^strings.Builder, e: Expr, color: Paren_Color = .White, indent: int = 0) {
    paren_colors := theme.PAREN_COLORS
    #partial switch e.kind {
    case .Int:
        fmt.sbprintf(buf, "%v%v%v", theme.DEBUG_INT, e.op, theme.RESET)
    case .Str:
        fmt.sbprintf(buf, "%v\"%v\"%v", theme.DEBUG_STRING, e.op, theme.RESET)
    case .Var:
        if e.op[0] == '$' {
            fmt.sbprintf(buf, "%v%v%v", theme.DEBUG_NAME, e.op, theme.RESET)
        } else {
            fmt.sbprintf(buf, "%v%v%v", theme.DEBUG_OP, e.op, theme.RESET)
        }
    case .Atom:
        write_indent(buf, indent)
        fmt.sbprintf(buf, "%v%v%v(%v", theme.DEBUG_LOOKUP, e.op, theme.LOCATION, theme.RESET)
        for arg, i in e.args {
            if i > 0 { fmt.sbprintf(buf, "%v, %v", theme.LOCATION, theme.RESET) }
            write_expr(buf, arg, Paren_Color((int(color) + 1) % 6))
        }
        fmt.sbprintf(buf, "%v)%v", theme.LOCATION, theme.RESET)

    case .Or:
        write_indent(buf, indent)
        fmt.sbprintf(buf, "%vUnion%v\n", theme.DEBUG_GROUP, theme.RESET)
        for arg, i in e.args {
            if i > 0 {
                fmt.sbprintln(buf)
                write_indent(buf, indent + 1)
                fmt.sbprintf(buf, "%v---------%v\n", theme.DEBUG_GROUP, theme.RESET)
            }
            write_expr(buf, arg, color, indent + 1)
        }

    case .And:
        for arg, i in e.args {
            if i > 0 { fmt.sbprintln(buf) }
            write_expr(buf, arg, color, indent)
        }

    case .Binary:
        fmt.sbprintf(buf, "%v(%v", paren_colors[color], theme.RESET)
        for arg, i in e.args {
            if i > 0 { fmt.sbprintf(buf, " %v ", e.op) }
            write_expr(buf, arg, Paren_Color((int(color) + 1) % 6))
        }
        fmt.sbprintf(buf, "%v)%v", paren_colors[color], theme.RESET)
    case .Unary:
        assert(len(e.args) == 1)
        fmt.sbprint(buf, "-")
        write_expr(buf, e.args[0], color)
    }
}

@private
write_indent :: proc(buf: ^strings.Builder, indent: int) {
    for _ in 0..<indent { fmt.sbprint(buf, "    ") }
}
