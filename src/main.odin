package termite

import "core:fmt"
import "core:os"

import compiler "./compiler"

main :: proc() {
    args := os.args
    if len(args) == 1 {
        fmt.printf("usage: %v <file>", args[0])
        return
    }
    _, ok := compiler.compile_source(args[1], debug = true)
    if !ok {
        os.exit(1)
    }
}
