package termite

import "core:fmt"
import "core:os"

import compiler "./compiler"
import parser "./parser"

main :: proc() {
    args := os.args
    if len(args) == 1 {
        fmt.printf("usage: %v <file>", args[0])
        return
    }
    c, ok := compiler.compile_source(args[1], debug = true)
    if !ok {
        if c.parse_error_count > 0 {
            fmt.println("Recovered program")
            parser.print_program(c.program)
        }
        os.exit(1)
    }
}
