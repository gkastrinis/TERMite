#+private file
package parser

import "core:fmt"
import "core:strings"
import "core:testing"

import theme "../theme"

@(test)
test_format_diagnostic :: proc(t: ^testing.T) {
    PREFIX :: theme.FILE + "test.tr" + theme.LOCATION
    cases := [?]struct {
        line: string,
        diagnostic: Diagnostic,
        expected: string,
    }{
        {
            "y = 1 + 2, z",
            {message = "Type mismatch", primary = {{0,1,1}, {1,1,2}}, secondary = {{4,1,5}, {9,1,10}}},
            PREFIX + "(1:1)" + theme.RESET + " Type mismatch\n" + theme.ERROR + "y" + theme.RESET +
            " = 1 + 2, z\n" + theme.ERROR + "^~~~~~~~~" + theme.RESET,
        },
        {
            "x +",
            {message = "Expected expression after '+'", primary = {{2,1,3}, {3,1,4}}, secondary = {{0,1,1}, {1,1,2}}},
            PREFIX + "(1:3)" + theme.RESET + " Expected expression after '+'\nx " + theme.ERROR + "+" + theme.RESET +
            "\n" + theme.ERROR + "~~^" + theme.RESET,
        },
        {
            "def f()",
            {message = "Expected ':'", primary = {{7,1,8}, {7,1,8}}},
            PREFIX + "(1:8)" + theme.RESET + " Expected ':'\ndef f()" + theme.ERROR + theme.RESET +
            "\n       " + theme.ERROR + "^" + theme.RESET,
        },
        {
            "foo(x,)",
            {message = "Expected expression after ','", primary = {{5,1,6}, {6,1,7}}},
            PREFIX + "(1:6)" + theme.RESET + " Expected expression after ','\nfoo(x" + theme.ERROR + "," + theme.RESET + ")" +
            "\n     " + theme.ERROR + "^" + theme.RESET,
        },
        {
            "\tx\t!=\ty",
            {
                message = "Unsupported comparison chaining",
                primary = {{3,1,4}, {5,1,6}},
                secondary = {{1,1,2}, {2,1,3}},
                hint = "Separate the comparisons.",
            },
            PREFIX + "(1:4)" + theme.RESET + " Unsupported comparison chaining\n    x   " + theme.ERROR + "!=" + theme.RESET + "  y" +
            "\n    " + theme.ERROR + "~~~~^^" + theme.RESET +
            "\n" + theme.HINT + "Separate the comparisons." + theme.RESET,
        },
    }

    for c in cases {
        source := Source{name = "test.tr", lines = source_lines(c.line, context.temp_allocator)}
        buf: strings.Builder
        defer strings.builder_destroy(&buf)
        format_diagnostic(&buf, source, c.diagnostic)
        actual := strings.to_string(buf)
        testing.expect(t, actual == c.expected, fmt.tprintf("Expected %q, got %q", c.expected, actual))
    }
}
