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
    first_error := rand.int_max(count + 1) if invalid else -1
    for i in 0..<count {
        c.pending_separator = true
        if i == first_error || (i > first_error && invalid && rand.int_max(4) == 0) {
            gen_error(&c)
            // Keep a following '=' from turning a standalone '!' into '!='.
            gen_separator(&c)
            c.pending_separator = false
        }
        generators[rand.int_max(len(generators))](&c)
    }
    if invalid && first_error == count {
        c.pending_separator = count > 0
        if rand.int_max(2) == 0 { gen_unterminated_string(&c) }
        else { gen_error(&c) }
    } else {
        switch rand.int_max(3) {
        case 1: gen_separator(&c)
        case 2:
            if ends_in_divide(&c) { write_source(&c, " ") }
            write_source(&c, gen_comment(gen_length(), "", context.allocator))
        }
    }
    emit(&c, .End_Of_File, "")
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
    return true
}

check_arbitrary :: proc(t: ^testing.T) -> bool {
    data := make([]byte, gen_length())
    for &b in data { b = byte(rand.int_max(256)) }
    reader := strings.Reader{s = string(data)}
    tok := tokenizer.init(strings.reader_to_stream(&reader), context.allocator)
    offset := 0
    row, col := u32(1), u32(1)
    for _ in 0..=len(data) {
        token := tokenizer.next_token(&tok)
        if (token.kind == .Error) != (token.error_kind != .None) { break }
        r := token.range
        ordered := r.start.row > row || (r.start.row == row && r.start.col >= col)
        advanced := r.stop.row > r.start.row || (r.stop.row == r.start.row && r.stop.col > r.start.col)
        if !ordered || (!advanced && token.kind != .End_Of_File) { break }
        if r.start.offset < offset || r.stop.offset > len(data) { break }
        if token.kind == .End_Of_File {
            if r.start == r.stop && r.stop.offset == len(data) { return true }
            break
        }
        if r.stop.offset <= r.start.offset { break }
        if token.kind == .Error && token.value != string(data[r.start.offset:r.stop.offset]) { break }
        offset = r.stop.offset
        row, col = r.stop.row, r.stop.col
    }
    fmt.eprintf("Invalid error kind, value, range or termination for bytes %v\n", data)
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
