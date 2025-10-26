A lua bytecode compiler in Zig.

*I don't plan do do any more work on this at the current time. This is visible
here for the interested passer-by.*

The parser was written targeting 5.4, although the bytecode generation
targeted 5.3 (based on the specification/examples I was using).

Primarily written as a learning exercise. Vast majority of the implementation
is written from scratch, with a few minor things (e.g. fpb representation)
taken from lua 5.4 source.

### Status

 - Tokenizer (100%)
 - Parser (100%)
 - Bytecode Generator (50%)


### Example

```
$ zig build
$ cat simple.lua
for i,v in pairs(t) do print(i,v) end
$ ./zig-out/bin/luac simple.lua
function <simple.lua> (11 instructions)
0 params, 0 slots, 1 upvalue, 5 locals, 3 constants, 0 functions
 0      gettabup    0 0 -0    ; - "pairs"
 1      gettabup    1 0 -1    ; - "t"
 2      call        0 2 0
 3      jmp         0 5
 4      gettabup    5 0 -2    ; - "print"
 5      move        6 3
 6      move        7 4
 7      call        5 3 0
 8      tforcall    0 0 2
 9      tforloop    2 -6
 10     return      0 1
constants (3)
 0      "pairs"
 1      "t"
 2      "print"
locals (5)
 0      (for generator)
 1      (for state)
 2      (for control)
 3      i
 4      v
upvalues (1)
 0      _ENV   1      0
```

