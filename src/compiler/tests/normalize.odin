package tests

import "core:mem"
import vmem "core:mem/virtual"
import "core:strings"
import "core:testing"

import compiler ".."
import parser "../../parser"

rule_to_string :: proc(allocator: mem.Allocator, rule: parser.Rule) -> string {
    builder := strings.builder_make(allocator = allocator)
    for arg, i in rule.head {
        if i > 0 { strings.write_string(&builder, ", ") }
        strings.write_string(&builder, parser.expr_to_string(arg, allocator))
    }
    strings.write_string(&builder, ": ")
    strings.write_string(&builder, parser.expr_to_string(rule.body, allocator))
    return strings.to_string(builder)
}

@(test)
test_normalize :: proc(t: ^testing.T) {
    arena: vmem.Arena
    err := vmem.arena_init_growing(&arena)
    assert(err == nil)
    defer vmem.arena_destroy(&arena)
    allocator := vmem.arena_allocator(&arena)

    inputs := make(map[string]string, allocator)

    inputs["def foo(x, y): bar(x, y)"] = "foo(x, y): bar(x, y)"
    inputs["def foo(x): bar(x + 1)"] = "foo(x): (bar($1) , +(x, 1, $1))"
    inputs["def foo(x * 2): bar(x)"] = "foo($1): (bar(x) , *(x, 2, $1))"
    inputs["def foo(x): bar(x + 1), baz(x * 2)"] = "foo(x): (bar($1) , +(x, 1, $1) , baz($2) , *(x, 2, $2))"
    inputs["def foo(x, y), bar(x, y): baz(x, y)"] = "foo(x, y), bar(x, y): baz(x, y)"
    inputs["def foo(x, y): (bar(x) ; baz(y / 2))"] = "foo(x, y): bar(x)\nfoo(x, y): (baz($1) , /(y, 2, $1))"
    inputs["def foo(x, y): (bar(x), baz(y / 2)) ; (qux(x), quux(y))"] = "foo(x, y): (bar(x) , baz($1) , /(y, 2, $1))\nfoo(x, y): (qux(x) , quux(y))"

    for input, expected in inputs {
        reader := strings.Reader{s = input}
        stream := strings.reader_to_stream(&reader)

        p := parser.init(parser.Source{stream = stream, lines = parser.source_lines(input, allocator)}, allocator)
        c := compiler.Compiler{program = parser.parse(&p), next_temp_id = 1}
        compiler.normalize(&c)

        actual := strings.builder_make(allocator = allocator)
        for rule, i in c.program.rules {
            if i > 0 { strings.write_byte(&actual, '\n') }
            strings.write_string(&actual, rule_to_string(allocator, rule))
        }
        testing.expect_value(t, strings.to_string(actual), expected)
    }
}

@(test)
test_normalized_locations :: proc(t: ^testing.T) {
    arena: vmem.Arena
    err := vmem.arena_init_growing(&arena)
    assert(err == nil)
    defer vmem.arena_destroy(&arena)
    allocator := vmem.arena_allocator(&arena)

    input := "decl bar(x:Int, y:Int)\ndef foo(x): bar(x + 1), (baz(x) ; qux(x))"
    reader := strings.Reader{s = input}
    source := parser.Source{stream = strings.reader_to_stream(&reader), lines = parser.source_lines(input, allocator)}
    p := parser.init(source, allocator)
    c := compiler.Compiler{program = parser.parse(&p), next_temp_id = 1}
    testing.expect_value(t, len(p.diagnostics), 0)
    original := c.program.rules[0].body
    call := original.args[0]
    arithmetic := call.args[0]

    compiler.normalize(&c)
    testing.expect_value(t, len(c.program.rules), 2)
    for rule in c.program.rules {
        body := rule.body
        testing.expect_value(t, body.first_token.range, original.first_token.range)
        testing.expect_value(t, body.last_token.range, original.last_token.range)
        testing.expect_value(t, body.args[0].first_token.range, call.first_token.range)
        testing.expect_value(t, body.args[0].last_token.range, call.last_token.range)
        generated := [?]parser.Expr{body.args[0].args[0], body.args[1]}
        for expr in generated {
            testing.expect_value(t, expr.first_token.range, arithmetic.first_token.range)
            testing.expect_value(t, expr.last_token.range, arithmetic.last_token.range)
        }
    }
}
