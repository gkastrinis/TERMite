#+private file
package parser

import "core:fmt"
import "core:strings"
import "core:testing"
import theme "../theme"

Syntax_Case :: struct {
    input, message: string,
    row, col: int,
    marker: string,
}

@(test)
test_syntax_errors :: proc(t: ^testing.T) {
    // Includes the commented examples in examples/syntax_errors.tr.
    cases := [?]Syntax_Case{
        {"def wat(x) : x = 1 @",  `Unexpected character "@"`, 1, 20, "^"},
        {"def wat(x) : x = 1 (",  "Expected def or decl", 1, 20, "^"},
        {"def wat(x) : x = 1 ( 2", "Expected def or decl", 1, 20, "^"},
        {"def wat(x) : x = 4 +", "Expected expression after '+'", 1, 20, "~~^"},
        {"def 1 : x = 1", "Expected rule head", 1, 5, "^"},
        {"def foo(x, y): , bar(x, y)", "Unexpected symbol", 1, 16, "^"},
        {"def foo():\n    bar(), x > 1 !=   2 * 10", "Unsupported comparison chaining", 2, 18, "~~~~~~^^"},
        {"def bad(): x !", "Expected '=' after '!'", 1, 14, "^"},
        {"def f(x y): true", "Expected ',' or ')'", 1, 9, "^"},
        {"def f(x,): true", "Expected expression after ','", 1, 8, "^"},
        {"decl a(x:Int,,y:Int)", "Expected field name", 1, 14, "^"},
        {"decl foo(x:Int)\ndecl foo(y:Int)", "Relation already declared", 2, 6, "^^^"},

        {"def wat(x) : -", "Expected expression after '-'", 1, 14, "^"},
        {"def wat(x):", "Expected rule body", 1, 12, "^"},
        {"def wat(x) : x =", "Expected expression after '='", 1, 16, "~~^"},
        {"def wat(x) : foo(x", "Expected ',' or ')'", 1, 19, "^"},
        {"def wat(x) : foo(", "Expected expression after '('", 1, 18, "^"},
        {"def wat(x) : foo(x,", "Expected expression after ','", 1, 20, "^"},
        {"def wat(x) : (x + )", "Expected expression after '+'", 1, 17, "~~^"},
        {"def wat(x) : (", "Expected expression after '('", 1, 15, "^"},
        {"def wat(x) : foo(x,)", "Expected expression after ','", 1, 19, "^"},
        {"def f(): (x", "Expected ')'", 1, 12, "^"},
        {"def", "Expected rule head", 1, 4, "^"},
        {"def f()", "Expected ':'", 1, 8, "^"},
        {"decl f(x:Int", "Expected ',' or ')'", 1, 13, "^"},

        {"decl", "Expected relation name", 1, 5, "^"},
        {"decl f", "Expected '('", 1, 7, "^"},
        {"decl f(", "Expected field name", 1, 8, "^"},
        {"decl f(x", "Expected ':'", 1, 9, "^"},
        {"decl f(x:", "Expected field type", 1, 10, "^"},
        {"decl f(x:Int,", "Expected field name", 1, 14, "^"},
        {"def f", "Expected '('", 1, 6, "^"},
        {"def f(),", "Expected rule head", 1, 9, "^"},
        {"def f(): ()", "Expected expression after '('", 1, 10, "^"},
        {"def f(): foo(x y)", "Expected ',' or ')'", 1, 16, "^"},
        {"def f(): foo(bar(x))", "Unexpected nested atom", 1, 14, "^^^"},
        {"def f(): x +   ", "Expected expression after '+'", 1, 12, "~~^"},
        {"def f(): (x   ", "Expected ')'", 1, 12, "^"},
    }

    for c in cases {
        for suffix in ([?]string{"", "\ndef boundary(x): x = 1", "\ndecl kept()"}) {
            input := fmt.tprintf("%s%s", c.input, suffix)
            reader := strings.Reader{s = input}
            p := init(Source{
                stream = strings.reader_to_stream(&reader),
                lines = source_lines(input, context.temp_allocator),
            }, context.temp_allocator)
            output: strings.Builder
            defer strings.builder_destroy(&output)
            p.diagnostic_output = &output
            program := parse(&p)
            diagnostic := strings.to_string(output)
            header := fmt.tprintf("(%d:%d)%s %s\n", c.row, c.col, theme.RESET, c.message)
            padding := c.col - 1 - strings.count(c.marker, "~")
            marker := fmt.tprintf("\n%*s%s%s%s\n", padding, "", theme.ERROR, c.marker, theme.RESET)
            testing.expect(t, p.error_count == 1, input)
            testing.expect(t, strings.contains(diagnostic, header), fmt.tprintf("%s\nExpected %sGot %s", input, header, diagnostic))
            testing.expect(t, strings.contains(diagnostic, marker), fmt.tprintf("%s\nExpected %sGot %s", input, marker, diagnostic))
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
