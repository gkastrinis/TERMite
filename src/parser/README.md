# Parser

The parser reads tokens from the `tokenizer` package. `parse` processes relation
declarations and rule definitions and returns a `Program` containing a
`relations` map and a `rules` array. `Parser` holds the state used while parsing.

`parse_expr` parses one expression into an `Expr` tree.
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
disallowed, including inside parentheses. `true` and `false` parse as atoms
named `$true` and `$false`.

The parser flattens repeated same-kind AND and OR operators into one expression
node with multiple `args`. Precedence and parentheses preserve nested groups.

## Relation declarations and rules

```text
Program       = { Declaration | Rule } ;
Declaration   = "decl", Identifier, "(", [ Field, { ",", Field } ], ")" ;
Field         = Identifier, ":", Identifier ;
Rule          = "def", Atom, { ",", Atom }, ":", Expr ;
Atom          = Lookup ;
```

A declaration gives each field a name and a type. A rule head can introduce
a relation without a prior declaration.

```text
decl parent(person:Str, child:Str)
def grandparent(x, z): parent(x, y), parent(y, z)
```

## Diagnostics

When parsing a program, the parser skips malformed input up to the next
`def`, `decl` or EOF. It leaves the keyword available to start the next item.

For chained comparisons such as `x < y < z`, the parser prints a diagnostic
and returns an `.Error` expression. Some syntax errors still trigger assertions
or panics. `parse_expr` does not check whether it consumed the entire input.

`print_expr` and `print_program` are debug-oriented colored printers.

## Expression fuzzing

Run `odin test src/parser/tests` from the repository root. The expression test
generates 500 valid expressions starting at seed 42. It checks node kinds,
operators, values, child order and full input consumption. Each seed has its
own random state and a budget of 20 grammar expansions beyond a simple leaf.

To replay a failure, use the seed printed by the test. For example,

```sh
odin test src/parser/tests -define:FUZZ_SEED=51 -define:FUZZ_CASES=1
```
