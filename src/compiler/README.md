# Compiler

## Validate

## Normalize

After normalization, subsequent passes can rely on these AST invariants for every rule.

- The head contains only atoms (`.Atom`).
- The body is either a single atom or a single top-level conjunction (`.And`) whose direct children are all atoms. Nested conjunctions and disjunctions (`.Or`) cannot remain.
- Every argument of every atom in the head and body is a variable (`.Var`), an integer literal (`.Int`), or a string literal (`.Str`).

Normalization lowers arithmetic expressions to atoms and splits disjunctions into separate rules. The order of atoms in a conjunction has no semantic significance.

At the end of the pass, `normalize` checks every output rule against these invariants. A violation is an internal compiler error in normalization and should be reported as a compiler bug.

## Type inference
