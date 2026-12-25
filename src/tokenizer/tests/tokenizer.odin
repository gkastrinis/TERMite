package tests

import "core:fmt"
import "core:mem"
import vmem "core:mem/virtual"
import "core:strings"
import "core:testing"

import tokenizer ".."

tokenize_input :: proc(tok: ^tokenizer.Tokenizer, input: string) -> string {
    builder: strings.Builder
    _, err := strings.builder_init(&builder, tok.allocator)
    assert(err == nil)
    for {
        t := tokenizer.next_token(tok)
        if t.kind == .End_Of_File { break }
        value := input[t.range.start.offset:t.range.stop.offset] if t.kind == .Error else t.value
        strings.write_string(&builder, fmt.tprintf("%v:%v||", t.kind, value))
    }
    return strings.to_string(builder)
}

@(test)
test_tokens :: proc(t: ^testing.T) {
    arena: vmem.Arena
    err := vmem.arena_init_growing(&arena)
    assert(err == nil)
    defer vmem.arena_destroy(&arena)
    allocator := vmem.arena_allocator(&arena)

    inputs := make(map[string]string, allocator)

    inputs[`// hello world 1+2/3`] = ""
    inputs[`/`] = "Divide:/||"
    inputs[`"1" "" "asfds//by\"\\\xe"`] =
        `Str:1||Str:||Str:asfds//by\"\\\xe||`
    inputs[`foo"bar"123""def"x"`] = "Identifier:foo||Str:bar||Int:123||Str:||Def:def||Str:x||"
    inputs[`<==`] = "Less_Than_Or_Equal:<=||Equal:=||"
    inputs[`<<=`] = "Less_Than:<||Less_Than_Or_Equal:<=||"
    inputs[`"a""b"`] = "Str:a||Str:b||"
    inputs[`foo/42`] = "Identifier:foo||Divide:/||Int:42||"
    inputs[`-42`] = "Minus:-||Int:42||"
    inputs[`(def)`] = "Left_Paren:(||Def:def||Right_Paren:)||"
    inputs[`123+foo`] = "Int:123||Plus:+||Identifier:foo||"
    inputs[`123 67889 0`] = "Int:123||Int:67889||Int:0||"
    inputs[`xyz`] = "Identifier:xyz||"
    inputs[`// hello world 1+2/3
x y 123 x123`] = `Identifier:x||Identifier:y||Int:123||Identifier:x123||`
    inputs[`def`] = `Def:def||`
    inputs[`decl`] = `Decl:decl||`
    inputs[`true`] = `True:true||`
    inputs[`false`] = `False:false||`
    inputs[`false123`] = `Identifier:false123||`
    inputs[`false12 def32 decla truea _x1q2 _`] =
        `Identifier:false12||Identifier:def32||Identifier:decla||Identifier:truea||Identifier:_x1q2||Identifier:_||`
    for ending in ([?]string{"\r", "\n", "\r\n"}) {
        input := fmt.aprintf("1/2// \" // 🐜 !%strue", ending, allocator = allocator)
        inputs[input] = "Int:1||Divide:/||Int:2||True:true||"
    }
    inputs[`/ // comment`] = "Divide:/||"
    inputs[`1/2//noooo`] = "Int:1||Divide:/||Int:2||"
    inputs[`1+2-3*4^5%54/3//1000`] =
        "Int:1||Plus:+||Int:2||Minus:-||Int:3||Multiply:*||Int:4||Power:^||Int:5||Modulo:%||Int:54||Divide:/||Int:3||"
    inputs[`=!=<<=>>=():,;`] = "Equal:=||Not_Equal:!=||Less_Than:<||Less_Than_Or_Equal:<=||Greater_Than:>||Greater_Than_Or_Equal:>=||Left_Paren:(||Right_Paren:)||Colon::||Comma:,||Semicolon:;||"
    inputs[`+-*/%^`] = "Plus:+||Minus:-||Multiply:*||Divide:/||Modulo:%||Power:^||"

    inputs[`123 456abc`] = "Int:123||Error:456a||Identifier:bc||"
    inputs[`123 456$$`] = "Int:123||Error:456$||Error:$||"
    inputs[`123 abc$123`] = "Int:123||Error:abc$||Int:123||"
    inputs[`123 false$123`] = "Int:123||Error:false$||Int:123||"
    inputs[`"`] = "Error:\"||"
    inputs[`"hello ther`] = "Error:\"hello ther||"
    inputs[`"hello there\"`] = `Error:"hello there\"||`
    inputs[`"hello there\`] = `Error:"hello there\||`
    inputs[`!def @!decl !=`] = "Error:!||Def:def||Error:@||Error:!||Decl:decl||Not_Equal:!=||"
    inputs[`abc!`] = "Identifier:abc||Error:!||"

    for input, expected in inputs {
        reader := strings.Reader{s = input}
        stream := strings.reader_to_stream(&reader)
        tok := tokenizer.init(stream, allocator)
        actual := tokenize_input(&tok, input)
        testing.expect_value(t, actual, expected)
    }
}

@(test)
test_eof_does_not_advance_column :: proc(t: ^testing.T) {
    inputs := [?]string{"!", "//comment"}
    for input in inputs {
        reader := strings.Reader{s = input}
        tok := tokenizer.init(strings.reader_to_stream(&reader), context.temp_allocator)
        token := tokenizer.next_token(&tok)
        testing.expect_value(t, token.range.stop.col, u32(len(input) + 1))
    }
}

@(test)
test_line_endings :: proc(t: ^testing.T) {
    for ending in ([?]string{"\r", "\n", "\r\n"}) {
        input := fmt.tprintf("// comment%s%s\"a%sb\"%sdef%s", ending, ending, ending, ending, ending)
        reader := strings.Reader{s = input}
        tok := tokenizer.init(strings.reader_to_stream(&reader), context.temp_allocator)
        str := tokenizer.next_token(&tok)
        testing.expect_value(t, str.value, fmt.tprintf("a%sb", ending))
        n := len(ending)
        testing.expect_value(t, str.range, tokenizer.Range{{10+2*n, 3, 1}, {14+3*n, 4, 3}})
        testing.expect_value(t, tokenizer.next_token(&tok).range, tokenizer.Range{{14+4*n, 5, 1}, {17+4*n, 5, 4}})
        testing.expect_value(t, tokenizer.next_token(&tok).range, tokenizer.Range{{len(input), 6, 1}, {len(input), 6, 1}})
    }
}
