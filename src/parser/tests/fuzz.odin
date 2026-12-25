package tests

import "core:fmt"
import "core:math/rand"
import vmem "core:mem/virtual"
import "core:strings"
import "core:testing"
import parser ".."

FUZZ_SEED :: #config(FUZZ_SEED, 42)
FUZZ_CASES :: #config(FUZZ_CASES, 500)

Generator :: struct {
    source: strings.Builder,
    remaining: int,
}

emit :: proc(g: ^Generator, token: string) {
    spaces := [?]string{"", "", "", " ", " ", "\t", "\n", "\r\n"}
    strings.write_string(&g.source, spaces[rand.int_max(len(spaces))])
    strings.write_string(&g.source, token)
}

// Limit the total number of expansions, including recursive groups and powers.
expand :: proc(g: ^Generator, odds: int) -> bool {
    if g.remaining == 0 || rand.int_max(odds) != 0 { return false }
    g.remaining -= 1
    return true
}

Level :: enum {Or, And, Comparison, Add, Multiply, Unary, Power, Primary}

// Emit the grammar directly so the oracle doesn't use the parser's precedence table.
generate :: proc(g: ^Generator, level: Level, allow_lookup: bool) -> parser.Expr {
    switch level {
    case .Primary:
        if expand(g, 5) {
            emit(g, "(")
            e := generate(g, .Or, allow_lookup)
            emit(g, ")")
            return e
        }
        if allow_lookup && expand(g, 4) {
            emit(g, "lookup")
            emit(g, "(")
            e := parser.Expr{kind = .Atom, op = "lookup"}
            for i in 0..<rand.int_max(4) {
                if i > 0 { emit(g, ",") }
                append(&e.args, generate(g, .Add, false))
            }
            emit(g, ")")
            return e
        }
        leaves := [?]struct{source: string, kind: parser.Expr_Kind, op: string}{
            {"x", .Var, "x"}, {"defa", .Var, "defa"}, {"123", .Int, "123"},
            {"\"αβ\"", .Str, "αβ"}, {"true", .Atom, "$true"}, {"false", .Atom, "$false"},
        }
        leaf := leaves[rand.int_max(len(leaves))]
        emit(g, leaf.source)
        return parser.Expr{kind = leaf.kind, op = leaf.op}
    case .Unary:
        if expand(g, 4) {
            emit(g, "-")
            return parser.make_expr(context.allocator, .Unary, "--", generate(g, .Unary, allow_lookup))
        }
        return generate(g, .Power, allow_lookup)
    case .Power:
        base := generate(g, .Primary, allow_lookup)
        if !expand(g, 4) { return base }
        emit(g, "^")
        return parser.make_expr(context.allocator, .Binary, "^", base, generate(g, .Unary, allow_lookup))
    case .Or, .And, .Comparison, .Add, .Multiply:
        tighter := Level(int(level) + 1)
        lhs := generate(g, tighter, allow_lookup)
        for expand(g, 5) {
            kind := parser.Expr_Kind.Binary
            op: string
            #partial switch level {
            case .Or: kind, op = .Or, ";"
            case .And: kind, op = .And, ","
            case .Comparison:
                ops := [?]string{"=", "!=", "<", "<=", ">", ">="}
                kind, op = .Atom, ops[rand.int_max(len(ops))]
            case .Add: op = "+" if rand.int_max(2) == 0 else "-"
            case .Multiply:
                ops := [?]string{"*", "/", "%"}
                op = ops[rand.int_max(len(ops))]
            }
            emit(g, op)
            rhs := generate(g, tighter, allow_lookup)
            if level == .Comparison { return parser.make_expr(context.allocator, kind, op, lhs, rhs) }
            if (level == .Or || level == .And) && lhs.kind == kind {
                append(&lhs.args, rhs)
            } else {
                lhs = parser.make_expr(context.allocator, kind, op, lhs, rhs)
            }
        }
        return lhs
    }
    unreachable()
}

matches :: proc(actual, expected: parser.Expr) -> bool {
    if actual.kind != expected.kind || actual.op != expected.op || len(actual.args) != len(expected.args) {
        fmt.eprintf("Got %v %q (%d children), expected %v %q (%d children)\n",
            actual.kind, actual.op, len(actual.args), expected.kind, expected.op, len(expected.args))
        return false
    }
    for child, i in expected.args {
        if !matches(actual.args[i], child) { return false }
    }
    return true
}

@(test)
test_fuzz_expressions :: proc(t: ^testing.T) {
    arena: vmem.Arena
    err := vmem.arena_init_growing(&arena)
    assert(err == nil)
    defer vmem.arena_destroy(&arena)
    context.allocator = vmem.arena_allocator(&arena)
    for i in 0..<FUZZ_CASES {
        seed := u64(FUZZ_SEED) + u64(i)
        state := rand.create_u64(seed)
        context.random_generator = rand.default_random_generator(&state)
        g := Generator{source = strings.builder_make(context.allocator), remaining = 20}
        expected := generate(&g, .Or, true)
        input := strings.to_string(g.source)
        reader := strings.Reader{s = input}
        p := parser.init(parser.Source{
            stream = strings.reader_to_stream(&reader),
            lines = parser.source_lines(input, context.allocator),
        }, context.allocator)
        actual := parser.parse_expr(&p)
        if !matches(actual, expected) || !p.has_lookahead || p.lookahead.kind != .End_Of_File {
            fmt.eprintf("Expression %q (lookahead %v)\n", input, p.lookahead.kind)
            fmt.eprintf("Replay with -define:FUZZ_SEED=%d -define:FUZZ_CASES=1\n", seed)
            testing.expect(t, false)
            return
        }
        vmem.arena_free_all(&arena)
    }
}
