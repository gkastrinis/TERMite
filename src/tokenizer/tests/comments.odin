package tests

import "core:fmt"
import "core:math/rand"
import "core:mem"
import vmem "core:mem/virtual"
import "core:strings"
import "core:testing"

import tokenizer ".."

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

@(test)
test_generated_comments :: proc(t: ^testing.T) {
    state := rand.create_u64(42)
    context.random_generator = rand.default_random_generator(&state)
    arena: vmem.Arena
    err := vmem.arena_init_growing(&arena)
    assert(err == nil)
    defer vmem.arena_destroy(&arena)
    allocator := vmem.arena_allocator(&arena)

    endings := [?]string{"\n", "\r", "\r\n", ""}
    for ending in endings {
        for length in 0..<128 {
            comment := gen_comment(length, ending, allocator)
            suffix := "" if ending == "" else "true"
            input := fmt.aprintf("1/2%s%s", comment, suffix, allocator = allocator)
            reader := strings.Reader{s = input}
            tok := tokenizer.init(strings.reader_to_stream(&reader), allocator)
            expected := "Int:1||Divide:/||Int:2||"
            if ending != "" { expected = "Int:1||Divide:/||Int:2||True:true||" }
            if !testing.expect_value(t, tokenize_input(&tok), expected) {
                fmt.eprintf("Input %q\n", input)
                return
            }
        }
    }
}
