#+private file
package parser

import "core:fmt"
import "core:strings"
import "core:testing"

Syntax_Case :: struct {
    input, message: string,
    row, col: int,
    marker: string, // An empty marker denotes a zero-width insertion.
}

@(test)
test_syntax_errors :: proc(t: ^testing.T) {
    cases := [?]Syntax_Case{
        {"def wat(x) : x = 1 @",  `Unexpected character "@"`, 1, 20, "^"},
        {"def wat(x) : x = 1 (",  "Expected def or decl", 1, 20, "^"},
        {"def wat(x) : x = 1 ( 2", "Expected def or decl", 1, 20, "^"},
        {"def wat(x) : x = 4 +", "Expected expression after '+'", 1, 20, "~~^"},
        {"def f(true): false", "'true' is only allowed in a rule body", 1, 7, "^^^^"},
        {"def f((false)): true", "'false' is only allowed in a rule body", 1, 8, "^^^^^"},
        {"def true : true", "Cannot use 'true' as a relation name", 1, 5, "^^^^"},
        {"def f(), false : true", "Cannot use 'false' as a relation name", 1, 10, "^^^^^"},
        {"def true() : true", "Cannot use 'true' as a relation name", 1, 5, "^^^^"},
        {"def f(): false()", "Cannot use 'false' as a relation name", 1, 10, "^^^^^"},
        {"def 1 : x = 1", "Expected relation", 1, 5, "^"},
        {"def foo(x, y): , bar(x, y)", "Unexpected ','", 1, 16, "^"},
        {"def foo():\n    bar(), x > 1 !=   2 * 10", "Unsupported comparison chaining", 2, 18, "~~~~~~^^"},
        {"def bad(): x !", "Expected '=' after '!'", 1, 14, "^"},
        {"def f(x y): true", "Expected ',' or ')'", 1, 8, ""},
        {"def f(x,): true", "Expected expression after ','", 1, 8, "^"},
        {"decl a(x:Int,,y:Int)", "Expected field name", 1, 14, "^"},
        {"decl foo(x:Int)\ndecl foo(y:Int)", "Relation already declared", 2, 6, "^^^"},

        {"def wat(x) : -", "Expected expression after '-'", 1, 14, "^"},
        {"def wat(x):", "Expected rule body", 1, 12, ""},
        {"def wat(x) : x =", "Expected expression after '='", 1, 16, "~~^"},
        {"def wat(x) : foo(x", "Expected ',' or ')'", 1, 19, ""},
        {"def wat(x) : foo(", "Expected expression after '('", 1, 18, ""},
        {"def wat(x) : foo(x,", "Expected expression after ','", 1, 20, ""},
        {"def wat(x) : (x + )", "Expected expression after '+'", 1, 17, "~~^"},
        {"def wat(x) : (", "Expected expression after '('", 1, 15, ""},
        {"def wat(x) : foo(x,)", "Expected expression after ','", 1, 19, "^"},
        {"def wat(x) : foo(x,    )", "Expected expression after ','", 1, 20, ""},
        {"def wat(x) : foo(x,\t)", "Expected expression after ','", 1, 20, ""},
        {"def f(): (x", "Expected ')'", 1, 12, ""},
        {"def", "Expected relation", 1, 4, ""},
        {"def f()", "Expected ':'", 1, 8, ""},
        {"decl f(x:Int", "Expected ',' or ')'", 1, 13, ""},

        {"decl 123(x:Int)", "Expected relation name", 1, 6, "^^^"},
        {"decl f(123:Int)", "Expected field name", 1, 8, "^^^"},
        {"decl f(x:123)", "Expected field type", 1, 10, "^^^"},
        {"decl f(x=Int)", "Expected ':'", 1, 9, "^"},
        {"def f() = true", "Expected ':'", 1, 9, "^"},
        {"decl f(x:)", "Expected field type", 1, 9, "^"},
        {"decl f(x Int)", "Expected ':'", 1, 9, ""},
        {"def f() true", "Expected ':'", 1, 8, ""},
        {"decl", "Expected relation name", 1, 5, ""},
        {"decl f", "Expected '('", 1, 7, ""},
        {"decl f(", "Expected field name", 1, 8, ""},
        {"decl f(x", "Expected ':'", 1, 9, ""},
        {"decl f(x:", "Expected field type", 1, 10, ""},
        {"decl f(x: @)", `Unexpected character "@"`, 1, 11, "^"},
        {"decl f(x:Int,", "Expected field name", 1, 14, ""},
        {"def f", "Expected '('", 1, 6, ""},
        {"def f(),", "Expected relation", 1, 9, ""},
        {"def f(), : true", "Expected relation", 1, 10, "^"},
        {"def f(): ()", "Expected expression after '('", 1, 10, "^"},
        {"def f(): foo(x y)", "Expected ',' or ')'", 1, 15, ""},
        {"def f(): foo(bar(x))", "Unexpected nested atom", 1, 14, "^^^"},
        {"def f(): x +   ", "Expected expression after '+'", 1, 12, "~~^"},
        {"def f(): (x   ", "Expected ')'", 1, 12, ""},
    }

    for c in cases {
        for suffix in ([?]string{"", "\ndef boundary(x): x = 1", "\ndecl kept()"}) {
            input := fmt.tprintf("%s%s", c.input, suffix)
            reader := strings.Reader{s = input}
            p := init(Source{
                stream = strings.reader_to_stream(&reader),
                lines = source_lines(input, context.temp_allocator),
            }, context.temp_allocator)
            program := parse(&p)
            if !testing.expect(t, len(p.diagnostics) == 1, input) { continue }
            d := p.diagnostics[0]
            testing.expect(t, d.kind == .Syntax, input)
            testing.expect(t, d.message == c.message, fmt.tprintf("%s\nExpected %s, got %s", input, c.message, d.message))
            testing.expect(t, int(d.primary.start.row) == c.row && int(d.primary.start.col) == c.col,
                fmt.tprintf("%s\nExpected primary position (%v:%v), got (%v:%v)",
                    input, c.row, c.col, d.primary.start.row, d.primary.start.col))
            width := int(d.primary.stop.col) - int(d.primary.start.col)
            testing.expect(t, width == strings.count(c.marker, "^"), input)
            underline := strings.count(c.marker, "~")
            if underline > 0 {
                testing.expect(t, int(d.secondary.start.row) == c.row && int(d.secondary.start.col) == c.col - underline,
                    fmt.tprintf("%s\nExpected secondary position (%v:%v), got (%v:%v)",
                        input, c.row, c.col - underline, d.secondary.start.row, d.secondary.start.col))
            } else {
                testing.expect(t, d.secondary == {}, input)
            }
            if strings.has_prefix(suffix, "\ndef") {
                if testing.expect(t, len(program.rules) > 0, input) {
                    testing.expect(t, program.rules[len(program.rules)-1].head[0].op == "boundary", input)
                }
            } else if strings.has_prefix(suffix, "\ndecl") {
                testing.expect(t, "kept" in program.relations, input)
            }
        }
    }
}
