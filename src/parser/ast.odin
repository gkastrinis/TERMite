package parser

import "core:mem"

import tokenizer "../tokenizer"

Type :: enum {Any, Int, Str, Error}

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
    declared_at: tokenizer.Position,
    arity: int,
    fields: [dynamic]string,
    types: [dynamic]Type,
}

Rule :: struct {
    id: int,
    head: [dynamic]Expr,
    body: Expr,
    original_id: int,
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

str_to_type :: proc(s: string) -> Type {
    if s == "Int" { return .Int }
    if s == "Str" { return .Str }
    return .Error
}
