# Tokenizer

Initialize the tokenizer with `tok := tokenizer.init(stream, allocator)` using
an `io.Stream`. Each call to `tokenizer.next_token(&tok)` returns one `Token`.
Each token has a `kind` from `Token_Kind` and a string `value`.

The tokenizer skips spaces, tabs, CR, LF, and `//` line comments.
CR, LF, and CRLF each advance one row and reset
the column to 1. String values preserve the original line endings.

Token ranges are half-open. Slice the original input with
`input[token.range.start.offset:token.range.stop.offset]`. Offsets count
bytes from zero. Rows and columns start at one. Each rune, including a tab,
counts as one column, as does each malformed UTF-8 byte. CRLF uses two
bytes and advances one row.

## Lexical rules

| Token | Lexical form |
| --- | --- |
| Identifier | `[A-Za-z_][A-Za-z0-9_]*` |
| Integer | `[0-9]+` |
| String | `"..."` (a backslash escapes the next rune) |
| Keywords | `def`, `decl`, `true`, `false` |
| Punctuation and operators | `(` `)` `,` `;` `:` `=` `!=` `<` `<=` `>` `>=` `+` `-` `*` `/` `%` `^` |

Identifiers and integers use ASCII characters. Keywords are recognized only
when the complete identifier matches: `false` is a keyword, while `false123` is
an identifier.

A double quote starts a string even immediately after a word or number.
For example, `foo"bar"123` produces an identifier, a string and an integer.

A string token's `value` excludes the surrounding quotes and retains its escape
characters. The backslash only controls whether the next quote closes the
string; escape sequences are not decoded.

## Errors and end of input

Check `token.kind == .Error` first, then inspect `token.error_kind`.
Error tokens have an empty `value`. To retrieve the offending bytes, slice the
original source with `source[token.range.start.offset:token.range.stop.offset]`.
All other tokens, including EOF, have `error_kind == .None`.

| Error kind | Example input | Meaning |
| --- | --- | --- |
| `Unexpected_Character` | `@` | Cannot start a token |
| `Invalid_Identifier` | `foo$` | Invalid character in an identifier |
| `Invalid_Integer` | `12a` | Invalid character in an integer |
| `Unterminated_String` | `"foo` | EOF before the closing quote |
| `Incomplete_Operator` | `!` | Missing `=` after `!` |
| `Invalid_UTF8` | Malformed or truncated UTF-8 | One error per invalid byte outside strings and comments |
| `Stream_Error` | Failed read | Inspect `token.stream_error` for the I/O error |

An invalid character or malformed token produces an `Error` token. The next
call resumes after the offending input. A lone `!` consumes only itself, so
`!def` yields an error followed by `Def`. An unterminated string consumes the
remaining input and the next call returns EOF.

A string or line comment containing invalid bytes produces one `Invalid_UTF8`
error for the whole construct. Scanning resumes after the closing quote or
line ending. If the string reaches EOF without a closing quote, `Invalid_UTF8`
takes precedence over `Unterminated_String`. A correctly encoded U+FFFD is valid UTF-8.

Ordinary EOF produces `End_Of_File`. Other read failures produce one `Error`
token with the original `io.Error` in `stream_error`. If a read fails during
lookahead, the error replaces the incomplete token. Subsequent calls return
`End_Of_File` without retrying the stream. Lexical errors leave `stream_error`
unset and allow tokenization to continue.

## Parser compatibility

The [parser](../parser/README.md) treats the `True` and `False` tokens as
atoms named `$true` and `$false`.

## Planned additions

- Underscores in integers, such as `1_000_000`
- Hexadecimal and octal integers
- Floating-point numbers
- Raw strings

## Future investigations

- Review the cost of cloning identifiers, keywords, integers and strings.
  Document who owns token values and how long they remain valid.
- Benchmark tokenization on ASCII-heavy programs to see how much time goes
  into byte-by-byte stream reads and UTF-8 decoding.

## Randomized tests

Run `odin test src/tokenizer/tests` from the repository root. Each fuzz test
runs 500 cases by default, starting at seed 42. Each case uses the next seed.
To replay a reported seed across all three tests, run

```sh
odin test src/tokenizer/tests -define:FUZZ_SEED=51 -define:FUZZ_CASES=1
```

Valid and malformed cases build the source and expected tokens together.
Generators in `tests/generators.odin` use `emit` for literal tokens, `emit_value`
when the value differs from the source, and `write_source` for skipped text.
The tests compare kinds, values and ranges, including tokens after lexical
errors, through EOF. Malformed UTF-8 produces one expected error per byte
outside strings and comments, or one for the entire string or comment.
The generator also tests truncated sequences at EOF. Arbitrary byte cases check range ordering and bounded token counts.
