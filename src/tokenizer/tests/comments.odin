package tests

import "core:math/rand"
import "core:mem"
import "core:strings"

// Only the caller-supplied ending may contain CR or LF. Use "" at EOF.
gen_comment :: proc(length: int, ending: string, allocator: mem.Allocator) -> string {
    fragments := [?]string{" ", "\t", "abc", "123", "def", "//", "/", "\"", "\\", "!", "@", "λ", "🐜"}
    builder := strings.builder_make(allocator)
    strings.write_string(&builder, "//")
    for _ in 0..<length {
        strings.write_string(&builder, fragments[rand.int_max(len(fragments))])
    }
    strings.write_string(&builder, ending)
    return strings.to_string(builder)
}
