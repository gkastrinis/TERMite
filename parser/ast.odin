package parser

import "core:fmt"
import "core:mem"
import "core:strings"

import theme "../theme"

Expr_Kind :: enum {
    // Expression with parser errors
    Error,
    // Logical Expressions
    Or, And, Atom,
    // Arithmetic Expressions
    Binary, Unary, Int, Str, Var,
}

Expr :: struct {
    kind: Expr_Kind,
    op: string,
    args: [dynamic]Expr,

    first_token: Token,
    last_token: Token,
}

Relation :: struct {
    name: string,
    arity: u8,
    fields: [dynamic]string,
    types: [dynamic]string,
}

Rule :: struct {
    id: u16,
    head: [dynamic]Expr,
    body: Expr,
    original_id: u16,
}

Program :: struct {
    allocator: mem.Allocator,
    relations: map[string]Relation,
    rules: [dynamic]Rule,
}

make_expr :: proc {
    make_expr_0,
    make_expr_1,
    make_expr_2,
}

@private
make_expr_0 :: proc(allocator: mem.Allocator, kind: Expr_Kind, op: string) -> Expr {
    return Expr{kind = kind, op = op, args = make([dynamic]Expr, 0, 0, allocator)}
}

@private
make_expr_1 :: proc(allocator: mem.Allocator, kind: Expr_Kind, op: string, a: Expr) -> Expr {
    e := Expr{kind = kind, op = op}
    e.args = make([dynamic]Expr, 0, 1, allocator)
    append(&e.args, a)
    return e
}

@private
make_expr_2 :: proc(allocator: mem.Allocator, kind: Expr_Kind, op: string, a: Expr, b: Expr) -> Expr {
    e := Expr{kind = kind, op = op}
    e.args = make([dynamic]Expr, 0, 2, allocator)
    append(&e.args, a)
    append(&e.args, b)
    return e
}

@private
to_expr_kind :: proc(t: Token) -> Expr_Kind {
    #partial switch t.kind {
    case TK.Equal, TK.Not_Equal, TK.Less_Than, TK.Less_Than_Or_Equal, TK.Greater_Than, TK.Greater_Than_Or_Equal:
        return .Atom
    case TK.Semicolon:
        return .Or
    case TK.Comma:
        return .And
    case TK.Plus, TK.Minus, TK.Multiply, TK.Divide, TK.Modulo, TK.Power:
        return .Binary
    case:
        panic("Unexpected token kind")
    }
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

Paren_Color :: enum {
    White, Green, Magenta, Grey, Yellow, Cyan
}

print_expr :: proc(e: Expr, color: Paren_Color = .White, indent: int = 0) {
    buf: strings.Builder
    defer strings.builder_destroy(&buf)
    write_expr(&buf, e, color, indent)
    fmt.print(strings.to_string(buf))
}

@private
write_indent :: proc(buf: ^strings.Builder, indent: int) {
    for _ in 0..<indent { fmt.sbprint(buf, "    ") }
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
                write_indent(buf, indent+1)
                fmt.sbprintf(buf, "%v---------%v\n", theme.DEBUG_GROUP, theme.RESET)
            }
            write_expr(buf, arg, color, indent+1)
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
        assert( len(e.args) == 1 )
        fmt.sbprint(buf, "-")
        write_expr(buf, e.args[0], color)
    }
}

print_relation :: proc(rel: Relation) {
    fmt.printf("%v%v%v/%v%v(", theme.DEBUG_META, rel.name, theme.RESET, rel.arity, theme.LOCATION)
    for field, i in rel.fields {
        if i > 0 { fmt.printf("%v, ", theme.LOCATION) }
        fmt.printf("%v%v%v:%v", theme.DEBUG_OP, field, theme.LOCATION, rel.types[i])
    }
    fmt.printf("%v)%v\n", theme.LOCATION, theme.RESET)
}

@private
rule_line_width :: proc(line: string) -> int {
    width := 0
    // Skip ANSI color sequences when measuring the printed line.
    in_color := false
    for ch in line {
        if ch == '\x1b' {
            in_color = true
        } else if in_color {
            if ch == 'm' { in_color = false }
        } else {
            width += 1
        }
    }
    return width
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

    lines := strings.split_lines(strings.to_string(buf))
    defer delete(lines)
    label := rule.original_id != 0 ? fmt.aprintf("#%v (#%v)", rule.id, rule.original_id) : fmt.aprintf("#%v", rule.id)
    defer delete(label)
    width := len(label) + 2
    for line in lines { width = max(width, rule_line_width(line)) }

    bar := strings.repeat("─", width + 2)
    defer delete(bar)
    remaining := width - len(label)
    fmt.printf("┌ %v%s%v %s┐\n", theme.RULE_ID, label, theme.RESET, bar[:remaining * len("─")])
    for line in lines {
        fmt.printf("│ %s%*s │\n", line, width - rule_line_width(line), "")
    }
    fmt.printf("└%s┘\n\n", bar)
}
