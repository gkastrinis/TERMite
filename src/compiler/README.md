# Compiler

## Validate

After validation succeeds, every rule satisfies these expression-context requirements.

- Each head atom takes only value expressions as arguments.
- The body is a logical expression. A logical expression is an atom with value arguments, or a conjunction (`.And`) or disjunction (`.Or`) of logical expressions.
- A value expression is a variable (`.Var`), an integer literal (`.Int`), a string literal (`.Str`), or a unary or binary arithmetic expression (`.Unary` or `.Binary`) whose operands are themselves value expressions.

Validation leaves the AST unchanged.

## Resolve relations

The compiler registers all rule heads before checking calls, so bodies can refer to later definitions.
The first head of an undeclared relation establishes its arity and initializes each field type to `Any`.
Heads and calls must match the established arity. Calls alone do not introduce relations.

The pass checks the original conjunctions and disjunctions before normalization can duplicate a call.

## Normalize

After normalization, subsequent passes can rely on these AST invariants for every rule.

- The head contains only atoms (`.Atom`).
- The body is either a single atom or a single top-level conjunction (`.And`) whose direct children are all atoms. Nested conjunctions and disjunctions (`.Or`) cannot remain.
- Every argument of every atom in the head and body is a variable (`.Var`), an integer literal (`.Int`), or a string literal (`.Str`).

Normalization lowers arithmetic expressions to atoms and splits disjunctions into separate rules. The order of atoms in a conjunction has no semantic significance.

At the end of the pass, `normalize` checks every output rule against these invariants. A violation is an internal compiler error in normalization and should be reported as a compiler bug.

## Type inference
