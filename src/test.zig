// All the following tests are adapted from
// https://the-ravi-programming-language.readthedocs.io/en/latest/lua_bytecode_reference.html

test "op_call 1" {
    try runTest(
        \\y()
        \\
    ,
        \\function <test> (3 instructions)
        \\0 params, 0 slots, 1 upvalue, 0 locals, 1 constants, 0 functions
        \\ 0      gettabup    0 0 -0    ; - "y"
        \\ 1      call        0 1 0
        \\ 2      return      0 1
        \\constants (1)
        \\ 0      "y"
        \\locals (0)
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

test "op_call 2" {
    try runTest(
        \\z(1,2,3)
        \\
    ,
        \\function <test> (6 instructions)
        \\0 params, 0 slots, 1 upvalue, 0 locals, 4 constants, 0 functions
        \\ 0      gettabup    0 0 -0    ; - "z"
        \\ 1      loadk       1 -1    ; 1
        \\ 2      loadk       2 -2    ; 2
        \\ 3      loadk       3 -3    ; 3
        \\ 4      call        0 4 0
        \\ 5      return      0 1
        \\constants (4)
        \\ 0      "z"
        \\ 1      1
        \\ 2      2
        \\ 3      3
        \\locals (0)
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

test "op_call 3" {
    try runTest(
        \\local p,q,r,s = z(y())
        \\
    ,
        // TODO: spread function into multiple parameters
        \\function <test> (6 instructions)
        \\0 params, 0 slots, 1 upvalue, 4 locals, 2 constants, 0 functions
        \\ 0      gettabup    0 0 -0    ; - "z"
        \\ 1      gettabup    4 0 -1    ; - "y"
        \\ 2      call        4 1 0
        \\ 3      call        0 2 0
        \\ 4      loadnil     1 2
        \\ 5      return      0 1
        \\constants (2)
        \\ 0      "z"
        \\ 1      "y"
        \\locals (4)
        \\ 0      p
        \\ 1      q
        \\ 2      r
        \\ 3      s
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

test "op_call 4" {
    try runTest(
        \\print(string.char(64))
        \\
    ,
        \\function <test> (7 instructions)
        \\0 params, 0 slots, 1 upvalue, 0 locals, 4 constants, 0 functions
        \\ 0      gettabup    0 0 -0    ; - "print"
        \\ 1      gettabup    1 0 -1    ; - "string"
        \\ 2      gettable    1 1 -2    ; - "char"
        \\ 3      loadk       2 -3    ; 64
        \\ 4      call        1 2 0
        \\ 5      call        0 2 0
        \\ 6      return      0 1
        \\constants (4)
        \\ 0      "print"
        \\ 1      "string"
        \\ 2      "char"
        \\ 3      64
        \\locals (0)
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

test "op_tailcall" {
    try runTest(
        \\function y() return x('foo', 'bar') end
        \\
    ,
        \\function <test> (3 instructions)
        \\0 params, 0 slots, 1 upvalue, 0 locals, 1 constants, 1 functions
        \\ 0      closure     0 -0
        \\ 1      settabup    0 -0 0    ; "y" -
        \\ 2      return      0 1
        \\constants (1)
        \\ 0      "y"
        \\locals (0)
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
        \\function <test> (6 instructions)
        \\0 params, 0 slots, 1 upvalue, 0 locals, 3 constants, 0 functions
        \\ 0      gettabup    0 0 -0    ; - "x"
        \\ 1      loadk       1 -1    ; "foo"
        \\ 2      loadk       2 -2    ; "bar"
        \\ 3      tailcall    0 3 0
        \\ 4      return      0 1
        \\ 5      return      0 1
        \\constants (3)
        \\ 0      "x"
        \\ 1      "foo"
        \\ 2      "bar"
        \\locals (0)
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

test "op_vararg 1" {
    try runTest(
        \\local a,b,c = ...
        \\
    ,
        \\function <test> (2 instructions)
        \\0 params, 0 slots, 0 upvalue, 3 locals, 0 constants, 0 functions
        \\ 0      vararg      0 4
        \\ 1      return      0 1
        \\constants (0)
        \\locals (3)
        \\ 0      a
        \\ 1      b
        \\ 2      c
        \\upvalues (0)
        \\
    );
}

test "op_vararg 2" {
    try runTest(
        \\local a = function(...) local a,b,c = ... end
        \\
    ,
        \\function <test> (2 instructions)
        \\0 params, 0 slots, 0 upvalue, 1 locals, 0 constants, 1 functions
        \\ 0      closure     0 -0
        \\ 1      return      0 1
        \\constants (0)
        \\locals (1)
        \\ 0      a
        \\upvalues (0)
        \\
        \\function <test> (2 instructions)
        \\0 params, 0 slots, 0 upvalue, 3 locals, 0 constants, 0 functions
        \\ 0      vararg      0 4
        \\ 1      return      0 1
        \\constants (0)
        \\locals (3)
        \\ 0      a
        \\ 1      b
        \\ 2      c
        \\upvalues (0)
        \\
    );
}

test "op_vararg 3" {
    try runTest(
        \\local a; a(...)
        \\
    ,
        // TODO: need a move
        \\function <test> (4 instructions)
        \\0 params, 0 slots, 0 upvalue, 1 locals, 0 constants, 0 functions
        \\ 0      loadnil     0 0
        \\ 1      vararg      2 3
        \\ 2      call        0 2 0
        \\ 3      return      0 1
        \\constants (0)
        \\locals (1)
        \\ 0      a
        \\upvalues (0)
        \\
    );
}

test "op_vararg 4" {
    try runTest(
        \\local a = {...}
        \\
    ,
        // TODO: vararg 0 1
        \\function <test> (4 instructions)
        \\0 params, 0 slots, 0 upvalue, 1 locals, 0 constants, 0 functions
        \\ 0      newtable    0 1 0
        \\ 1      vararg      1 2
        \\ 2      setlist     0 1 1
        \\ 3      return      0 1
        \\constants (0)
        \\locals (1)
        \\ 0      a
        \\upvalues (0)
        \\
    );
}

test "op_vararg 5" {
    try runTest(
        \\return ...
        \\
    ,
        \\function <test> (3 instructions)
        \\0 params, 0 slots, 0 upvalue, 0 locals, 0 constants, 0 functions
        \\ 0      vararg      0 1
        \\ 1      return      0 1
        \\ 2      return      0 1
        \\constants (0)
        \\locals (0)
        \\upvalues (0)
        \\
    );
}

test "op_loadbool 1" {
    try runTest(
        \\local a,b = true,false
        \\
    ,
        \\function <test> (3 instructions)
        \\0 params, 0 slots, 0 upvalue, 2 locals, 0 constants, 0 functions
        \\ 0      loadbool    0 1 0
        \\ 1      loadbool    1 0 0
        \\ 2      return      0 1
        \\constants (0)
        \\locals (2)
        \\ 0      a
        \\ 1      b
        \\upvalues (0)
        \\
    );
}

test "op_loadbool 2" {
    try runTest(
        \\local a = 5 > 2
        \\
    ,
        \\function <test> (5 instructions)
        \\0 params, 0 slots, 0 upvalue, 1 locals, 2 constants, 0 functions
        \\ 0      lt          1 -0 -1    ; 5 - 2
        \\ 1      jmp         0 1
        \\ 2      loadbool    0 0 1
        \\ 3      loadbool    0 1 0
        \\ 4      return      0 1
        \\constants (2)
        \\ 0      5
        \\ 1      2
        \\locals (1)
        \\ 0      a
        \\upvalues (0)
        \\
    );
}

test "op_eq 1" {
    try runTest(
        \\local x,y; return x ~= y
        \\
    ,
        \\function <test> (7 instructions)
        \\0 params, 0 slots, 0 upvalue, 2 locals, 0 constants, 0 functions
        \\ 0      loadnil     0 1
        \\ 1      eq          1 0 1
        \\ 2      jmp         0 1
        \\ 3      loadbool    2 0 1
        \\ 4      loadbool    2 1 0
        \\ 5      return      2 1
        \\ 6      return      0 1
        \\constants (0)
        \\locals (2)
        \\ 0      x
        \\ 1      y
        \\upvalues (0)
        \\
    );
}

test "op_eq 2" {
    try runTest(
        \\local x,y; if x ~= y then return "foo" else return "bar" end
        \\
    ,
        \\function <test> (10 instructions)
        \\0 params, 0 slots, 0 upvalue, 2 locals, 2 constants, 0 functions
        \\ 0      loadnil     0 1
        \\ 1      eq          1 0 1
        \\ 2      jmp         0 1
        \\ 3      loadbool    2 0 1
        \\ 4      loadbool    2 1 0
        \\ 5      loadk       4 -0    ; "foo"
        \\ 6      return      6 1
        \\ 7      loadk       2 -1    ; "bar"
        \\ 8      return      6 1
        \\ 9      return      0 1
        \\constants (2)
        \\ 0      "foo"
        \\ 1      "bar"
        \\locals (2)
        \\ 0      x
        \\ 1      y
        \\upvalues (0)
        \\
    );
}

test "op_eq 3" {
    try runTest(
        \\if 8 > 9 then return 8 elseif 5 >= 4 then return 5 else return 9 end
        \\
    ,
        // TODO: Redundant loadbool, incorrect with jump
        // TODO: Need to jump at end of statement to conditional exit
        \\function <test> (15 instructions)
        \\0 params, 0 slots, 0 upvalue, 0 locals, 4 constants, 0 functions
        \\ 0      lt          1 -0 -1    ; 8 - 9
        \\ 1      jmp         0 1
        \\ 2      loadbool    0 0 1
        \\ 3      loadbool    0 1 0
        \\ 4      loadk       2 -0    ; 8
        \\ 5      return      4 1
        \\ 6      le          1 -2 -3    ; 5 - 4
        \\ 7      jmp         0 1
        \\ 8      loadbool    0 0 1
        \\ 9      loadbool    0 1 0
        \\ 10     loadk       3 -2    ; 5
        \\ 11     return      5 1
        \\ 12     loadk       0 -1    ; 9
        \\ 13     return      5 1
        \\ 14     return      0 1
        \\constants (4)
        \\ 0      8
        \\ 1      9
        \\ 2      5
        \\ 3      4
        \\locals (0)
        \\upvalues (0)
        \\
    );
}

test "op_test 1" {
    try runTest(
        \\local a,b,c; c = a and b
        \\
    ,
        \\function <test> (5 instructions)
        \\0 params, 0 slots, 0 upvalue, 3 locals, 0 constants, 0 functions
        \\ 0      loadnil     0 2
        \\ 1      testset     2 0 0
        \\ 2      jmp         0 1
        \\ 3      move        2 1
        \\ 4      return      0 1
        \\constants (0)
        \\locals (3)
        \\ 0      a
        \\ 1      b
        \\ 2      c
        \\upvalues (0)
        \\
    );
}

test "op_test 2" {
    try runTest(
        \\local a,b; a = a and b
        \\
    ,
        \\function <test> (5 instructions)
        \\0 params, 0 slots, 0 upvalue, 2 locals, 0 constants, 0 functions
        \\ 0      loadnil     0 1
        \\ 1      test        0 0 0
        \\ 2      jmp         0 1
        \\ 3      move        0 1
        \\ 4      return      0 1
        \\constants (0)
        \\locals (2)
        \\ 0      a
        \\ 1      b
        \\upvalues (0)
        \\
    );
}

test "op_test 3" {
    try runTest(
        \\local a,b,c; c = a or b
        \\
    ,
        \\function <test> (5 instructions)
        \\0 params, 0 slots, 0 upvalue, 3 locals, 0 constants, 0 functions
        \\ 0      loadnil     0 2
        \\ 1      testset     2 0 1
        \\ 2      jmp         0 1
        \\ 3      move        2 1
        \\ 4      return      0 1
        \\constants (0)
        \\locals (3)
        \\ 0      a
        \\ 1      b
        \\ 2      c
        \\upvalues (0)
        \\
    );
}

test "op_test 4" {
    try runTest(
        \\local a,b; a = a or b
        \\
    ,
        \\function <test> (5 instructions)
        \\0 params, 0 slots, 0 upvalue, 2 locals, 0 constants, 0 functions
        \\ 0      loadnil     0 1
        \\ 1      test        0 0 1
        \\ 2      jmp         0 1
        \\ 3      move        0 1
        \\ 4      return      0 1
        \\constants (0)
        \\locals (2)
        \\ 0      a
        \\ 1      b
        \\upvalues (0)
        \\
    );
}

test "op_test 5" {
    try runTest(
        \\local a,b,c; if a > b and a > c then return a end
        \\
    ,
        \\function <test> (15 instructions)
        \\0 params, 0 slots, 0 upvalue, 3 locals, 0 constants, 0 functions
        \\ 0      loadnil     0 2
        \\ 1      lt          1 0 1
        \\ 2      jmp         0 1
        \\ 3      loadbool    5 0 1
        \\ 4      loadbool    5 1 0
        \\ 5      lt          1 0 2
        \\ 6      jmp         0 1
        \\ 7      loadbool    6 0 1
        \\ 8      loadbool    6 1 0
        \\ 9      testset     3 5 0
        \\ 10     jmp         0 1
        \\ 11     move        3 6
        \\ 12     move        5 0
        \\ 13     return      9 1
        \\ 14     return      0 1
        \\constants (0)
        \\locals (3)
        \\ 0      a
        \\ 1      b
        \\ 2      c
        \\upvalues (0)
        \\
    );
}

test "op_test 6" {
    try runTest(
        \\if Done then return end
        \\
    ,
        // Wrong
        \\function <test> (2 instructions)
        \\0 params, 0 slots, 1 upvalue, 0 locals, 1 constants, 0 functions
        \\ 0      gettabup    0 0 -0    ; - "Done"
        \\ 1      return      0 1
        \\constants (1)
        \\ 0      "Done"
        \\locals (0)
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

test "op_test 7" {
    try runTest(
        \\if Found and Match then return end
        \\
    ,
        // Wrong
        \\function <test> (6 instructions)
        \\0 params, 0 slots, 1 upvalue, 0 locals, 2 constants, 0 functions
        \\ 0      gettabup    2 0 -0    ; - "Found"
        \\ 1      gettabup    3 0 -1    ; - "Match"
        \\ 2      testset     0 2 0
        \\ 3      jmp         0 1
        \\ 4      move        0 3
        \\ 5      return      0 1
        \\constants (2)
        \\ 0      "Found"
        \\ 1      "Match"
        \\locals (0)
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

test "op_test 8" {
    try runTest(
        \\local a,b,c; a = a and b or c
        \\
    ,
        // Slightly Wrong
        \\function <test> (8 instructions)
        \\0 params, 0 slots, 0 upvalue, 3 locals, 0 constants, 0 functions
        \\ 0      loadnil     0 2
        \\ 1      testset     3 0 0
        \\ 2      jmp         0 1
        \\ 3      move        3 1
        \\ 4      testset     0 3 1
        \\ 5      jmp         0 1
        \\ 6      move        0 2
        \\ 7      return      0 1
        \\constants (0)
        \\locals (3)
        \\ 0      a
        \\ 1      b
        \\ 2      c
        \\upvalues (0)
        \\
    );
}

test "op_for 1" {
    try runTest(
        \\local a = 0; for i = 1,100,5 do a = a + i end
        \\
    ,
        \\function <test> (8 instructions)
        \\0 params, 0 slots, 0 upvalue, 5 locals, 4 constants, 0 functions
        \\ 0      loadk       0 -0    ; 0
        \\ 1      loadk       1 -1    ; 1
        \\ 2      loadk       2 -2    ; 100
        \\ 3      loadk       3 -3    ; 5
        \\ 4      forprep     1 1
        \\ 5      add         0 0 4
        \\ 6      forloop     1 -2
        \\ 7      return      0 1
        \\constants (4)
        \\ 0      0
        \\ 1      1
        \\ 2      100
        \\ 3      5
        \\locals (5)
        \\ 0      a
        \\ 1      (for index)
        \\ 2      (for limit)
        \\ 3      (for step)
        \\ 4      i
        \\upvalues (0)
        \\
    );
}

test "op_for 2" {
    try runTest(
        \\for i = 10,1,-1 do if i == 5 then break end end
    ,
        // TODO: Incorrect loadbool which is useless. Re-evaluate how expression rendering is occuring.
        // TODO: handle break
        \\function <test> (10 instructions)
        \\0 params, 0 slots, 0 upvalue, 4 locals, 4 constants, 0 functions
        \\ 0      loadk       0 -0    ; 10
        \\ 1      loadk       1 -1    ; 1
        \\ 2      loadk       2 -2    ; -1
        \\ 3      forprep     0 4
        \\ 4      eq          1 3 -3    ; - 5
        \\ 5      jmp         0 1
        \\ 6      loadbool    4 0 1
        \\ 7      loadbool    4 1 0
        \\ 8      forloop     0 -5
        \\ 9      return      0 1
        \\constants (4)
        \\ 0      10
        \\ 1      1
        \\ 2      -1
        \\ 3      5
        \\locals (4)
        \\ 0      (for index)
        \\ 1      (for limit)
        \\ 2      (for step)
        \\ 3      i
        \\upvalues (0)
        \\
    );
}

test "op_tfor 1" {
    try runTest(
        \\for i,v in pairs(t) do print(i,v) end
        \\
    ,
        \\function <test> (11 instructions)
        \\0 params, 0 slots, 1 upvalue, 5 locals, 3 constants, 0 functions
        \\ 0      gettabup    0 0 -0    ; - "pairs"
        \\ 1      gettabup    1 0 -1    ; - "t"
        \\ 2      call        0 2 0
        \\ 3      jmp         0 5
        \\ 4      gettabup    5 0 -2    ; - "print"
        \\ 5      move        6 3
        \\ 6      move        7 4
        \\ 7      call        5 3 0
        \\ 8      tforcall    0 0 2
        \\ 9      tforloop    2 -6
        \\ 10     return      0 1
        \\constants (3)
        \\ 0      "pairs"
        \\ 1      "t"
        \\ 2      "print"
        \\locals (5)
        \\ 0      (for generator)
        \\ 1      (for state)
        \\ 2      (for control)
        \\ 3      i
        \\ 4      v
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

test "op_closure 1" {
    try runTest(
        \\function x() end; function y() end
        \\
    ,
        \\function <test> (5 instructions)
        \\0 params, 0 slots, 1 upvalue, 0 locals, 2 constants, 2 functions
        \\ 0      closure     0 -0
        \\ 1      settabup    0 -0 0    ; "x" -
        \\ 2      closure     0 -1
        \\ 3      settabup    0 -1 0    ; "y" -
        \\ 4      return      0 1
        \\constants (2)
        \\ 0      "x"
        \\ 1      "y"
        \\locals (0)
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
        \\function <test> (1 instructions)
        \\0 params, 0 slots, 0 upvalue, 0 locals, 0 constants, 0 functions
        \\ 0      return      0 1
        \\constants (0)
        \\locals (0)
        \\upvalues (0)
        \\
        \\function <test> (1 instructions)
        \\0 params, 0 slots, 0 upvalue, 0 locals, 0 constants, 0 functions
        \\ 0      return      0 1
        \\constants (0)
        \\locals (0)
        \\upvalues (0)
        \\
    );
}

test "op_closure 2" {
    try runTest(
        \\local u,v; function p() return v end
        \\
    ,
        // TODO: last getupval should be slot 0
        // TODO: last v should be in index 1
        \\function <test> (4 instructions)
        \\0 params, 0 slots, 1 upvalue, 2 locals, 1 constants, 1 functions
        \\ 0      loadnil     0 1
        \\ 1      closure     2 -0
        \\ 2      settabup    0 -0 2    ; "p" -
        \\ 3      return      0 1
        \\constants (1)
        \\ 0      "p"
        \\locals (2)
        \\ 0      u
        \\ 1      v
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
        \\function <test> (3 instructions)
        \\0 params, 0 slots, 1 upvalue, 0 locals, 0 constants, 0 functions
        \\ 0      getupval    0 1
        \\ 1      return      0 1
        \\ 2      return      0 1
        \\constants (0)
        \\locals (0)
        \\upvalues (1)
        \\ 0      v      0      1
        \\
    );
}

test "op_closure 3" {
    try runTest(
        \\local u,v; function p() u=1; local function q() return v end end
        \\
    ,
        // v should be an upval in first closure
        // last getupval should refer to slot 0
        \\function <test> (4 instructions)
        \\0 params, 0 slots, 1 upvalue, 2 locals, 1 constants, 1 functions
        \\ 0      loadnil     0 1
        \\ 1      closure     2 -0
        \\ 2      settabup    0 -0 2    ; "p" -
        \\ 3      return      0 1
        \\constants (1)
        \\ 0      "p"
        \\locals (2)
        \\ 0      u
        \\ 1      v
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
        \\function <test> (4 instructions)
        \\0 params, 0 slots, 1 upvalue, 1 locals, 1 constants, 1 functions
        \\ 0      loadk       0 -0    ; 1
        \\ 1      setupval    0 0
        \\ 2      closure     0 -0
        \\ 3      return      0 1
        \\constants (1)
        \\ 0      1
        \\locals (1)
        \\ 1      q
        \\upvalues (1)
        \\ 0      u      0      0
        \\
        \\function <test> (3 instructions)
        \\0 params, 0 slots, 1 upvalue, 0 locals, 0 constants, 0 functions
        \\ 0      getupval    0 1
        \\ 1      return      0 1
        \\ 2      return      0 1
        \\constants (0)
        \\locals (0)
        \\upvalues (1)
        \\ 0      v      0      1
        \\
    );
}

test "op_newtable" {
    try runTest(
        \\local a = {}
        \\
    ,
        \\function <test> (2 instructions)
        \\0 params, 0 slots, 0 upvalue, 1 locals, 0 constants, 0 functions
        \\ 0      newtable    0 0 0
        \\ 1      return      0 1
        \\constants (0)
        \\locals (1)
        \\ 0      a
        \\upvalues (0)
        \\
    );
}

test "op_setlist 1" {
    try runTest(
        \\local q = {1,2,3,4,5,}
        \\
    ,
        \\function <test> (8 instructions)
        \\0 params, 0 slots, 0 upvalue, 1 locals, 5 constants, 0 functions
        \\ 0      newtable    0 5 0
        \\ 1      loadk       1 -0    ; 1
        \\ 2      loadk       2 -1    ; 2
        \\ 3      loadk       3 -2    ; 3
        \\ 4      loadk       4 -3    ; 4
        \\ 5      loadk       5 -4    ; 5
        \\ 6      setlist     0 5 1
        \\ 7      return      0 1
        \\constants (5)
        \\ 0      1
        \\ 1      2
        \\ 2      3
        \\ 3      4
        \\ 4      5
        \\locals (1)
        \\ 0      q
        \\upvalues (0)
        \\
    );
}

test "op_setlist 2" {
    try runTest(
        \\local q = {1,2,3,4,5,6,7,8,9,0,1,2,3,4,5,6,7,8,9,0,1,2,3,4,5,6,7,8,9,0,1,2,3,4,5,6,7,8,9,0,1,2,3,4,5,6,7,8,9,0,1,2,3,4,5,}
        \\
    ,
        \\function <test> (59 instructions)
        \\0 params, 0 slots, 0 upvalue, 1 locals, 10 constants, 0 functions
        \\ 0      newtable    0 30 0
        \\ 1      loadk       1 -0    ; 1
        \\ 2      loadk       2 -1    ; 2
        \\ 3      loadk       3 -2    ; 3
        \\ 4      loadk       4 -3    ; 4
        \\ 5      loadk       5 -4    ; 5
        \\ 6      loadk       6 -5    ; 6
        \\ 7      loadk       7 -6    ; 7
        \\ 8      loadk       8 -7    ; 8
        \\ 9      loadk       9 -8    ; 9
        \\ 10     loadk       10 -9    ; 0
        \\ 11     loadk       11 -0    ; 1
        \\ 12     loadk       12 -1    ; 2
        \\ 13     loadk       13 -2    ; 3
        \\ 14     loadk       14 -3    ; 4
        \\ 15     loadk       15 -4    ; 5
        \\ 16     loadk       16 -5    ; 6
        \\ 17     loadk       17 -6    ; 7
        \\ 18     loadk       18 -7    ; 8
        \\ 19     loadk       19 -8    ; 9
        \\ 20     loadk       20 -9    ; 0
        \\ 21     loadk       21 -0    ; 1
        \\ 22     loadk       22 -1    ; 2
        \\ 23     loadk       23 -2    ; 3
        \\ 24     loadk       24 -3    ; 4
        \\ 25     loadk       25 -4    ; 5
        \\ 26     loadk       26 -5    ; 6
        \\ 27     loadk       27 -6    ; 7
        \\ 28     loadk       28 -7    ; 8
        \\ 29     loadk       29 -8    ; 9
        \\ 30     loadk       30 -9    ; 0
        \\ 31     loadk       31 -0    ; 1
        \\ 32     loadk       32 -1    ; 2
        \\ 33     loadk       33 -2    ; 3
        \\ 34     loadk       34 -3    ; 4
        \\ 35     loadk       35 -4    ; 5
        \\ 36     loadk       36 -5    ; 6
        \\ 37     loadk       37 -6    ; 7
        \\ 38     loadk       38 -7    ; 8
        \\ 39     loadk       39 -8    ; 9
        \\ 40     loadk       40 -9    ; 0
        \\ 41     loadk       41 -0    ; 1
        \\ 42     loadk       42 -1    ; 2
        \\ 43     loadk       43 -2    ; 3
        \\ 44     loadk       44 -3    ; 4
        \\ 45     loadk       45 -4    ; 5
        \\ 46     loadk       46 -5    ; 6
        \\ 47     loadk       47 -6    ; 7
        \\ 48     loadk       48 -7    ; 8
        \\ 49     loadk       49 -8    ; 9
        \\ 50     loadk       50 -9    ; 0
        \\ 51     setlist     0 50 1
        \\ 52     loadk       1 -0    ; 1
        \\ 53     loadk       2 -1    ; 2
        \\ 54     loadk       3 -2    ; 3
        \\ 55     loadk       4 -3    ; 4
        \\ 56     loadk       5 -4    ; 5
        \\ 57     setlist     0 5 2
        \\ 58     return      0 1
        \\constants (10)
        \\ 0      1
        \\ 1      2
        \\ 2      3
        \\ 3      4
        \\ 4      5
        \\ 5      6
        \\ 6      7
        \\ 7      8
        \\ 8      9
        \\ 9      0
        \\locals (1)
        \\ 0      q
        \\upvalues (0)
        \\
    );
}

test "op_setlist 3" {
    try runTest(
        \\local q = {a=1,b=2,c=3,d=4,e=5,f=6,g=7,h=8,}
        \\
    ,
        \\function <test> (10 instructions)
        \\0 params, 0 slots, 0 upvalue, 1 locals, 16 constants, 0 functions
        \\ 0      newtable    0 0 8
        \\ 1      settable    0 -0 -1    ; "a" - 1
        \\ 2      settable    0 -2 -3    ; "b" - 2
        \\ 3      settable    0 -4 -5    ; "c" - 3
        \\ 4      settable    0 -6 -7    ; "d" - 4
        \\ 5      settable    0 -8 -9    ; "e" - 5
        \\ 6      settable    0 -10 -11    ; "f" - 6
        \\ 7      settable    0 -12 -13    ; "g" - 7
        \\ 8      settable    0 -14 -15    ; "h" - 8
        \\ 9      return      0 1
        \\constants (16)
        \\ 0      "a"
        \\ 1      1
        \\ 2      "b"
        \\ 3      2
        \\ 4      "c"
        \\ 5      3
        \\ 6      "d"
        \\ 7      4
        \\ 8      "e"
        \\ 9      5
        \\ 10     "f"
        \\ 11     6
        \\ 12     "g"
        \\ 13     7
        \\ 14     "h"
        \\ 15     8
        \\locals (1)
        \\ 0      q
        \\upvalues (0)
        \\
    );
}

test "op_setlist 4" {
    try runTest(
        \\return {1,2,3,a=1,b=2,c=3,foo()}
        \\
    ,
        \\function <test> (12 instructions)
        \\0 params, 0 slots, 1 upvalue, 0 locals, 7 constants, 0 functions
        \\ 0      newtable    0 4 3
        \\ 1      loadk       1 -0    ; 1
        \\ 2      loadk       2 -1    ; 2
        \\ 3      loadk       3 -2    ; 3
        \\ 4      settable    0 -3 -0    ; "a" - 1
        \\ 5      settable    0 -4 -1    ; "b" - 2
        \\ 6      settable    0 -5 -2    ; "c" - 3
        \\ 7      gettabup    7 0 -6    ; - "foo"
        \\ 8      call        7 1 0
        \\ 9      setlist     0 0 1
        \\ 10     return      0 1
        \\ 11     return      0 1
        \\constants (7)
        \\ 0      1
        \\ 1      2
        \\ 2      3
        \\ 3      "a"
        \\ 4      "b"
        \\ 5      "c"
        \\ 6      "foo"
        \\locals (0)
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

test "op_setlist 5" {
    try runTest(
        \\local a; return {a(), a(), a()}
        \\
    ,
        // TODO: call into same register is not correct, as this will overwrite the local; move should occur before call.
        \\function <test> (11 instructions)
        \\0 params, 0 slots, 0 upvalue, 1 locals, 0 constants, 0 functions
        \\ 0      loadnil     0 0
        \\ 1      newtable    1 3 0
        \\ 2      call        0 1 0
        \\ 3      move        2 0
        \\ 4      call        0 1 0
        \\ 5      move        3 0
        \\ 6      call        0 1 0
        \\ 7      move        4 0
        \\ 8      setlist     1 0 1
        \\ 9      return      1 1
        \\ 10     return      0 1
        \\constants (0)
        \\locals (1)
        \\ 0      a
        \\upvalues (0)
        \\
    );
}

test "op_gettable 1" {
    try runTest(
        \\local p = {}; p[1] = "foo"; return p["bar"]
        \\
    ,
        // TODO: move is redundant, should gettable into 1
        // TODO: return 4 1 should be return 1 2
        // TODO: nested tables need a bit of work
        \\function <test> (6 instructions)
        \\0 params, 0 slots, 0 upvalue, 1 locals, 3 constants, 0 functions
        \\ 0      newtable    0 0 0
        \\ 1      settable    0 -0 -1    ; 1 - "foo"
        \\ 2      gettable    0 0 -2    ; - "bar"
        \\ 3      move        1 0
        \\ 4      return      4 1
        \\ 5      return      0 1
        \\constants (3)
        \\ 0      1
        \\ 1      "foo"
        \\ 2      "bar"
        \\locals (1)
        \\ 0      p
        \\upvalues (0)
        \\
    );
}

test "op_self 1" {
    try runTest(
        \\foo.bar(foo, "baz")
        \\
    ,
        \\function <test> (6 instructions)
        \\0 params, 0 slots, 1 upvalue, 0 locals, 3 constants, 0 functions
        \\ 0      gettabup    0 0 -0    ; - "foo"
        \\ 1      gettable    0 0 -1    ; - "bar"
        \\ 2      gettabup    1 0 -0    ; - "foo"
        \\ 3      loadk       2 -2    ; "baz"
        \\ 4      call        0 3 0
        \\ 5      return      0 1
        \\constants (3)
        \\ 0      "foo"
        \\ 1      "bar"
        \\ 2      "baz"
        \\locals (0)
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

test "op_self 2" {
    try runTest(
        \\foo:bar("baz")
        \\
    ,
        \\function <test> (5 instructions)
        \\0 params, 0 slots, 1 upvalue, 0 locals, 3 constants, 0 functions
        \\ 0      gettabup    0 0 -0    ; - "foo"
        \\ 1      self        0 0 -1    ; - "bar"
        \\ 2      loadk       1 -2    ; "baz"
        \\ 3      call        0 2 0
        \\ 4      return      0 1
        \\constants (3)
        \\ 0      "foo"
        \\ 1      "bar"
        \\ 2      "baz"
        \\locals (0)
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

test "op_gettabup 1" {
    try runTest(
        \\a = 40; local b = a
        \\
    ,
        // TODO: loadk is redundant
        \\function <test> (4 instructions)
        \\0 params, 0 slots, 1 upvalue, 1 locals, 2 constants, 0 functions
        \\ 0      loadk       0 -1    ; 40
        \\ 1      settabup    0 -0 0    ; "a" -
        \\ 2      gettabup    0 0 -0    ; - "a"
        \\ 3      return      0 1
        \\constants (2)
        \\ 0      "a"
        \\ 1      40
        \\locals (1)
        \\ 0      b
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

test "op_concat 1" {
    try runTest(
        \\local x,y = "foo","bar"; return x..y..x..y
        \\
    ,
        \\function <test> (7 instructions)
        \\0 params, 0 slots, 0 upvalue, 2 locals, 2 constants, 0 functions
        \\ 0      loadk       0 -0    ; "foo"
        \\ 1      loadk       1 -1    ; "bar"
        \\ 2      concat      6 0 1
        \\ 3      concat      4 1 6
        \\ 4      concat      2 0 4
        \\ 5      return      2 1
        \\ 6      return      0 1
        \\constants (2)
        \\ 0      "foo"
        \\ 1      "bar"
        \\locals (2)
        \\ 0      x
        \\ 1      y
        \\upvalues (0)
        \\
    );
}

test "op_concat 2" {
    try runTest(
        \\local a = "foo".."bar".."baz"
        \\
    ,
        \\function <test> (6 instructions)
        \\0 params, 0 slots, 0 upvalue, 1 locals, 3 constants, 0 functions
        \\ 0      loadk       5 -1    ; "bar"
        \\ 1      loadk       6 -2    ; "baz"
        \\ 2      concat      2 5 6
        \\ 3      loadk       3 -0    ; "foo"
        \\ 4      concat      0 3 2
        \\ 5      return      0 1
        \\constants (3)
        \\ 0      "foo"
        \\ 1      "bar"
        \\ 2      "baz"
        \\locals (1)
        \\ 0      a
        \\upvalues (0)
        \\
    );
}

test "op_len 1" {
    try runTest(
        \\local a,b; a = #b; a= #"foo"
        \\
    ,
        \\function <test> (5 instructions)
        \\0 params, 0 slots, 0 upvalue, 2 locals, 1 constants, 0 functions
        \\ 0      loadnil     0 1
        \\ 1      len         0 1
        \\ 2      loadk       2 -0    ; "foo"
        \\ 3      len         0 2
        \\ 4      return      0 1
        \\constants (1)
        \\ 0      "foo"
        \\locals (2)
        \\ 0      a
        \\ 1      b
        \\upvalues (0)
        \\
    );
}

test "op_move" {
    try runTest(
        \\local a,b = 10; b = a
        \\
    ,
        \\function <test> (4 instructions)
        \\0 params, 0 slots, 0 upvalue, 2 locals, 1 constants, 0 functions
        \\ 0      loadk       0 -0    ; 10
        \\ 1      loadnil     1 0
        \\ 2      move        1 0
        \\ 3      return      0 1
        \\constants (1)
        \\ 0      10
        \\locals (2)
        \\ 0      a
        \\ 1      b
        \\upvalues (0)
        \\
    );
}

test "op_loadnil 1" {
    try runTest(
        \\local a,b,c,d,e = nil,nil,0
        \\
    ,
        \\function <test> (4 instructions)
        \\0 params, 0 slots, 0 upvalue, 5 locals, 1 constants, 0 functions
        \\ 0      loadnil     0 1
        \\ 1      loadk       2 -0    ; 0
        \\ 2      loadnil     3 1
        \\ 3      return      0 1
        \\constants (1)
        \\ 0      0
        \\locals (5)
        \\ 0      a
        \\ 1      b
        \\ 2      c
        \\ 3      d
        \\ 4      e
        \\upvalues (0)
        \\
    );
}

test "op_loadk 1" {
    try runTest(
        \\local a,b,c,d = 3,"foo",3,"foo"
        \\
    ,
        \\function <test> (5 instructions)
        \\0 params, 0 slots, 0 upvalue, 4 locals, 2 constants, 0 functions
        \\ 0      loadk       0 -0    ; 3
        \\ 1      loadk       1 -1    ; "foo"
        \\ 2      loadk       2 -0    ; 3
        \\ 3      loadk       3 -1    ; "foo"
        \\ 4      return      0 1
        \\constants (2)
        \\ 0      3
        \\ 1      "foo"
        \\locals (4)
        \\ 0      a
        \\ 1      b
        \\ 2      c
        \\ 3      d
        \\upvalues (0)
        \\
    );
}

test "op_binary 1" {
    try runTest(
        \\local a,b = 2,4; a = a + 4 * b - a / 2 ^ b % 3
        \\
    ,
        \\function <test> (9 instructions)
        \\0 params, 0 slots, 0 upvalue, 2 locals, 3 constants, 0 functions
        \\ 0      loadk       0 -0    ; 2
        \\ 1      loadk       1 -1    ; 4
        \\ 2      mul         4 -1 1    ; 4 -
        \\ 3      add         2 0 4
        \\ 4      pow         6 -0 1    ; 2 -
        \\ 5      div         4 0 6
        \\ 6      mod         3 4 -2    ; - 3
        \\ 7      sub         0 2 3
        \\ 8      return      0 1
        \\constants (3)
        \\ 0      2
        \\ 1      4
        \\ 2      3
        \\locals (2)
        \\ 0      a
        \\ 1      b
        \\upvalues (0)
        \\
    );
}

test "op_binary 2" {
    try runTest(
        \\local a = 4 + 7 + b; a = b + 4 * 7; a = b + 4 + 7
        \\
    ,
        \\function <test> (8 instructions)
        \\0 params, 0 slots, 1 upvalue, 1 locals, 5 constants, 0 functions
        \\ 0      gettabup    2 0 -1    ; - "b"
        \\ 1      add         0 -0 2    ; 11 -
        \\ 2      gettabup    1 0 -1    ; - "b"
        \\ 3      add         0 1 -2    ; - 28
        \\ 4      gettabup    2 0 -1    ; - "b"
        \\ 5      add         1 2 -3    ; - 4
        \\ 6      add         0 1 -4    ; - 7
        \\ 7      return      0 1
        \\constants (5)
        \\ 0      11
        \\ 1      "b"
        \\ 2      28
        \\ 3      4
        \\ 4      7
        \\locals (1)
        \\ 0      a
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

test "op_binary 3" {
    try runTest(
        \\local a = b + (4 + 7)
        \\
    ,
        \\function <test> (3 instructions)
        \\0 params, 0 slots, 1 upvalue, 1 locals, 2 constants, 0 functions
        \\ 0      gettabup    1 0 -0    ; - "b"
        \\ 1      add         0 1 -1    ; - 11
        \\ 2      return      0 1
        \\constants (2)
        \\ 0      "b"
        \\ 1      11
        \\locals (1)
        \\ 0      a
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

test "op_binary 4" {
    try runTest(
        \\local a = 1 / 0; local b = 1 + "1"
        \\
    ,
        \\function <test> (3 instructions)
        \\0 params, 0 slots, 0 upvalue, 2 locals, 3 constants, 0 functions
        \\ 0      div         0 -0 -1    ; 1 - 0
        \\ 1      add         1 -0 -2    ; 1 - "1"
        \\ 2      return      0 1
        \\constants (3)
        \\ 0      1
        \\ 1      0
        \\ 2      "1"
        \\locals (2)
        \\ 0      a
        \\ 1      b
        \\upvalues (0)
        \\
    );
}

test "op_unary 1" {
    try runTest(
        \\local p,q = 10,false; q,p = -p,not q
        \\
    ,
        // TODO: missing a move before return
        \\function <test> (5 instructions)
        \\0 params, 0 slots, 0 upvalue, 2 locals, 1 constants, 0 functions
        \\ 0      loadk       0 -0    ; 10
        \\ 1      loadbool    1 0 0
        \\ 2      unm         1 0
        \\ 3      not         0 1
        \\ 4      return      0 1
        \\constants (1)
        \\ 0      10
        \\locals (2)
        \\ 0      p
        \\ 1      q
        \\upvalues (0)
        \\
    );
}

test "op_unary 2" {
    try runTest(
        \\local a = - (7 / 4)
        \\
    ,
        \\function <test> (2 instructions)
        \\0 params, 0 slots, 0 upvalue, 1 locals, 1 constants, 0 functions
        \\ 0      loadk       0 -0    ; -1.75
        \\ 1      return      0 1
        \\constants (1)
        \\ 0      -1.75
        \\locals (1)
        \\ 0      a
        \\upvalues (0)
        \\
    );
}

test "multi-assign side-effects" {
    try runTest(
        \\local a, b = 0, 1, f()
        \\
    ,
        \\function <test> (5 instructions)
        \\0 params, 0 slots, 1 upvalue, 2 locals, 3 constants, 0 functions
        \\ 0      loadk       0 -0    ; 0
        \\ 1      loadk       1 -1    ; 1
        \\ 2      gettabup    2 0 -2    ; - "f"
        \\ 3      call        2 1 0
        \\ 4      return      0 1
        \\constants (3)
        \\ 0      0
        \\ 1      1
        \\ 2      "f"
        \\locals (2)
        \\ 0      a
        \\ 1      b
        \\upvalues (1)
        \\ 0      _ENV   1      0
        \\
    );
}

const std = @import("std");
const main = @import("main.zig");

fn runTest(source: [:0]const u8, expected: [:0]const u8) !void {
    const gpa = std.testing.allocator;

    // TODO: The following would be preferred, but it hits an unreachable. Track down.
    //var writer: std.io.Writer = .fixed(&buffer);
    var buffer: [8192]u8 = undefined;
    var aw: std.io.Writer.Allocating = .initOwnedSlice(gpa, &buffer);
    //defer aw.deinit();

    const written = try main.compile(gpa, "test", &aw.writer, source);
    try std.testing.expectEqualStrings(expected, buffer[0..written]);
}
