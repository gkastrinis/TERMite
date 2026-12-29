package compiler

import "core:fmt"

import parser "../parser"

@private
Expr :: parser.Expr
@private
Program :: parser.Program
@private
Rule :: parser.Rule
@private
Relation :: parser.Relation

Compiler :: struct {
    program: Program,
    original_rules: [dynamic]Rule,
    next_temp_id: int,
    debug: bool,
}

@private
Pass :: struct {
    name: string,
    run: proc(c: ^Compiler),
}

@private
passes := [?]Pass{
    {"Normalize", normalize},
    {"Type inference", infer_types},
}

compile_source :: proc(path: string, debug := false) -> (c: Compiler, ok: bool) {
    source := parser.load_source(path, context.allocator) or_return

    p := parser.init(source, context.allocator)
    program := parser.parse(&p)
    c = Compiler{program = program, next_temp_id = 1, debug = debug}
    if len(p.diagnostics) > 0 {
        for diagnostic in p.diagnostics {
            parser.render_diagnostic(source, diagnostic)
        }
        if debug {
            fmt.println("Recovered program")
            parser.print_program(program)
        }
        return c, false
    }
    for pass in passes {
        pass.run(&c)
        if c.debug {
            fmt.println(pass.name)
            parser.print_program(c.program)
        }
    }
    if !c.debug {
        parser.print_program(c.program)
    }
    return c, true
}
