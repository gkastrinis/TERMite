package parser

import "core:fmt"
import "core:mem"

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
}

Program :: struct {
    allocator: mem.Allocator,
    next_temp_id: u16,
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

@private
update_relation :: proc(program: ^Program, rel: Relation) {
    prev, exists := program.relations[rel.name]
    if !exists {
        program.relations[rel.name] = rel
        return
    }
    if prev.arity != rel.arity {
        panic("Arity error")
    }
}

@private
expr_type :: proc(e: Expr) -> string {
    #partial switch e.kind {
    case .Int: return "Int"
    case .Str: return "Str"
    case: return "Any"
    }
}

print_program :: proc(program: ^Program) {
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

@private
print_indent :: proc(indent: int) {
    for _ in 0..<indent { fmt.print("    ") }
}

print_expr :: proc(e: Expr, color: Paren_Color = .White, indent: int = 0) {
    paren_colors := clr.PAREN_COLORS
    #partial switch e.kind {
    case .Int:
        fmt.printf("%v%v%v", clr.DEBUG_INT, e.op, clr.RESET)
    case .Str:
        fmt.printf("%v\"%v\"%v", clr.DEBUG_STRING, e.op, clr.RESET)
    case .Var:
        if e.op[0] == '$' {
            fmt.printf("%v%v%v", clr.DEBUG_NAME, e.op, clr.RESET)
        } else {
            fmt.printf("%v%v%v", clr.DEBUG_OP, e.op, clr.RESET)
        }
    case .Atom:
        print_indent(indent)
        fmt.printf("%v%v%v(%v", clr.DEBUG_LOOKUP, e.op, clr.LOCATION, clr.RESET)
        for arg, i in e.args {
            if i > 0 { fmt.printf("%v, %v", clr.LOCATION, clr.RESET) }
            print_expr(arg, Paren_Color((int(color) + 1) % 6))
        }
        fmt.printf("%v)%v", clr.LOCATION, clr.RESET)

    case .Or:
        print_indent(indent)
        fmt.printf("%vUnion%v\n", clr.DEBUG_GROUP, clr.RESET)
        for arg, i in e.args {
            if i > 0 {
                fmt.println()
                print_indent(indent+1)
                fmt.printf("%v---------%v\n", clr.DEBUG_GROUP, clr.RESET)
            }
            print_expr(arg, color, indent+1)
        }

    case .And:
        for arg, i in e.args {
            if i > 0 { fmt.println() }
            print_expr(arg, color, indent)
        }

    case .Binary:
        fmt.printf("%v(%v", paren_colors[color], clr.RESET)
        for arg, i in e.args {
            if i > 0 { fmt.printf(" %v ", e.op) }
            print_expr(arg, Paren_Color((int(color) + 1) % 6))
        }
        fmt.printf("%v)%v", paren_colors[color], clr.RESET)
    case .Unary:
        assert( len(e.args) == 1 )
        fmt.print("-")
        print_expr(e.args[0], color)
    }
}

print_relation :: proc(rel: Relation) {
    fmt.printf("%v%v%v/%v%v(", clr.DEBUG_META, rel.name, clr.RESET, rel.arity, clr.LOCATION)
    for field, i in rel.fields {
        if i > 0 { fmt.printf("%v, ", clr.LOCATION) }
        fmt.printf("%v%v%v:%v", clr.DEBUG_OP, field, clr.LOCATION, rel.types[i])
    }
    fmt.printf("%v)%v\n", clr.LOCATION, clr.RESET)
}

@private
print_rule :: proc(rule: Rule) {
    fmt.printf("%v#%v                  %v\n", clr.RULE_ID, rule.id, clr.RESET)
    // for atom in rule.head {
    //     print_expr(atom)
    //     fmt.println()
    // }
    // fmt.println("<--")
    if !(rule.body.kind == .Atom && rule.body.op == "$true") {
        print_expr(rule.body, indent = 0)
        fmt.println()
    }
    for atom in rule.head {
        fmt.printf("%v--> %v", clr.RULE_ARROW, clr.RESET)
        print_expr(atom)
        fmt.println()
    }
    fmt.println()
}
