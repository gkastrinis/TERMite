package tests

import "core:fmt"
import "core:math/rand"
import vmem "core:mem/virtual"
import "core:strings"
import "core:testing"
import tokenizer ".."

FUZZ_SEED :: #config(FUZZ_SEED, 42)
FUZZ_CASES :: #config(FUZZ_CASES, 500)

generate :: proc(invalid: bool) -> Case {
    c := Case{row = 1, col = 1, source = strings.builder_make(context.allocator)}
    generators := [?]proc(^Case){
        gen_identifier, gen_keyword, gen_almost_keyword, gen_integer,
        gen_string, gen_symbol, gen_sequence,
    }
    count := rand.int_max(25)
    for _ in 0..<count {
        c.pending_separator = true
        generators[rand.int_max(len(generators))](&c)
    }
    if invalid {
        c.pending_separator = count > 0
        gen_error(&c)
    } else {
        switch rand.int_max(3) {
        case 1: gen_separator(&c)
        case 2:
            if ends_in_divide(&c) { write_source(&c, " ") }
            write_source(&c, gen_comment(gen_length(), "", context.allocator))
        }
        emit(&c, .End_Of_File, "")
    }
    return c
}

check_generated :: proc(t: ^testing.T, invalid: bool) -> bool {
    c := generate(invalid)
    input := strings.to_string(c.source)
    reader := strings.Reader{s = input}
    tok := tokenizer.init(strings.reader_to_stream(&reader), context.allocator)
    for expected, i in c.expected {
        actual := tokenizer.next_token(&tok)
        if !testing.expect_value(t, actual, expected) {
            fmt.eprintf("Token %d in %q\n", i, input)
            return false
        }
    }
    if invalid {
        again := tokenizer.next_token(&tok)
        if !testing.expect(t, again.kind == .Error && again.value == "PREV_ERR") {
            fmt.eprintf("Error did not persist for %q\n", input)
            return false
        }
    }
    return true
}

check_arbitrary :: proc(t: ^testing.T) -> bool {
    data := make([]byte, gen_length())
    for &b in data { b = byte(rand.int_max(256)) }
    reader := strings.Reader{s = string(data)}
    tok := tokenizer.init(strings.reader_to_stream(&reader), context.allocator)
    row, col := u32(1), u32(1)
    for _ in 0..=len(data) {
        token := tokenizer.next_token(&tok)
        r := token.range
        ordered := r.start_row > row || (r.start_row == row && r.start_col >= col)
        advanced := r.stop_row > r.start_row || (r.stop_row == r.start_row && r.stop_col > r.start_col)
        if !ordered || (!advanced && token.kind != .End_Of_File) { break }
        if token.kind == .End_Of_File || token.kind == .Error { return true }
        row, col = r.stop_row, r.stop_col
    }
    fmt.eprintf("Invalid range or no termination for bytes %v\n", data)
    testing.expect(t, false)
    return false
}

run_fuzz :: proc(t: ^testing.T, mode: enum{Valid, Invalid, Arbitrary}) {
    arena: vmem.Arena
    err := vmem.arena_init_growing(&arena)
    assert(err == nil)
    defer vmem.arena_destroy(&arena)
    for i in 0..<FUZZ_CASES {
        seed := u64(FUZZ_SEED) + u64(i)
        state := rand.create_u64(seed)
        context.random_generator = rand.default_random_generator(&state)
        context.allocator = vmem.arena_allocator(&arena)
        ok := check_arbitrary(t) if mode == .Arbitrary else check_generated(t, mode == .Invalid)
        if !ok {
            fmt.eprintf("Replay %v with -define:FUZZ_SEED=%d -define:FUZZ_CASES=1\n", mode, seed)
            return
        }
        vmem.arena_free_all(&arena)
    }
}

@(test)
test_fuzz_valid :: proc(t: ^testing.T) { run_fuzz(t, .Valid) }

@(test)
test_fuzz_invalid :: proc(t: ^testing.T) { run_fuzz(t, .Invalid) }

@(test)
test_fuzz_arbitrary :: proc(t: ^testing.T) { run_fuzz(t, .Arbitrary) }
