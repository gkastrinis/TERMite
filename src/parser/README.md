# Parser

The parser reads tokens from the `tokenizer` package. `parse` processes relation
declarations and rule definitions and returns a `Program` containing a
`relations` map and a `rules` array. `Parser` holds the state used while parsing.

The private `parse_expr` procedure parses one expression into an `Expr` tree.
An expression has a `kind`, an operator or value in `op`, and child expressions
in `args`.

## Expression operators

Higher precedence levels bind more tightly.

| Precedence | Operators | Associativity |
| ---: | --- | --- |
| 1 | OR (`;`) | left |
| 2 | AND (`,`) | left |
| 3 | `=`, `!=`, `<`, `<=`, `>`, `>=` | non-associative |
| 4 | `+`, `-` | left |
| 5 | `*`, `/`, `%` | left |
| 6 | unary `-` | prefix |
| 7 | `^` | right |

The expression grammar is:

```text
Expr           = Or_Expr ;
Or_Expr        = And_Expr, { ";", And_Expr } ;
And_Expr       = Comparison_Expr, { ",", Comparison_Expr } ;
Comparison_Expr = Arithmetic_Expr, [ Compare_Op, Arithmetic_Expr ] ;
Arithmetic_Expr = Add_Expr ;
Add_Expr       = Multiply_Expr, { ("+" | "-"), Multiply_Expr } ;
Multiply_Expr  = Unary_Expr, { ("*" | "/" | "%"), Unary_Expr } ;
Unary_Expr     = "-", Unary_Expr | Power_Expr ;
Power_Expr     = Primary, [ "^", Unary_Expr ] ;
Primary        = "(", Expr, ")"
               | Lookup
               | "true" | "false"
               | Integer
               | String
               | Identifier ;
Lookup         = Identifier, "(", [ Arithmetic_Expr, { ",", Arithmetic_Expr } ], ")" ;
Compare_Op     = "=" | "!=" | "<" | "<=" | ">" | ">=" ;
```

In this language, `;` means OR and `,` means AND. Unparenthesized lookup
arguments parse at arithmetic precedence, with commas separating arguments.
Parentheses can enclose a full expression. Nested lookups are currently
disallowed, including inside parentheses.
The literals `true` and `false` are allowed only in rule bodies. They parse as
atoms named `$true` and `$false`.

For AND and OR, the parser appends the right operand to the left node's
`args` when the left node has the same operator. For example, `(a, b), c`
has three children, while `a, (b, c)` keeps the inner AND as its second child.

## Relation declarations and rules

```text
Program       = { Declaration | Rule } ;
Declaration   = "decl", Identifier, "(", [ Field, { ",", Field } ], ")" ;
Field         = Identifier, ":", Identifier ;
Rule          = "def", Lookup, { ",", Lookup }, ":", Expr ;
```

A declaration gives each field a name and a type. Rule heads may use undeclared
relations. Only explicit declarations populate `Program.relations`.

```text
decl parent(person:Str, child:Str)
def grandparent(x, z): parent(x, y), parent(y, z)
```

## Diagnostics

`parse` collects diagnostics in `parser.diagnostics`. Call
`render_diagnostic(parser.source, d)` to print each diagnostic. Stream failures
produce `.Input` diagnostics. Lexical and syntax errors produce `.Syntax`
diagnostics.

When a declaration or rule fails to parse, the parser discards that item and
skips to the next `def`, `decl` or EOF. It leaves the keyword available to start
the next item. For example, `def bad(): x < y < z` records a diagnostic at
the second `<` and leaves `bad` out of `Program.rules`.

`print_expr` and `print_program` are debug-oriented colored printers.

## Future investigations

- Test deeply nested parentheses, repeated unary minus and long chains of
  powers. Consider a recursion limit that reports a diagnostic before the
  parser exhausts the stack.
- Simplify the stopping condition in `parse_expr_rhs` to
  `lookahead_prec < min_prec`. Verify that comparison chaining still produces
  a diagnostic and exponentiation remains right-associative.
- Review how the parser releases partially built declarations and rules
  after errors. Document AST ownership and allocator lifetime requirements,
  including whether callers should use a compilation-scoped arena.

## Expression fuzzing

Run `odin test src/parser` from the repository root. The expression test
generates 500 valid expressions starting at seed 42. It checks node kinds,
operators, values, child order and full input consumption. Each seed has its
own random state and a budget of 20 grammar expansions beyond a simple leaf.

To replay a failure, use the seed printed by the test. For example,

```sh
odin test src/parser -define:FUZZ_SEED=51 -define:FUZZ_CASES=1
```
