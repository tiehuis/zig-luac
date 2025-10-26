const std = @import("std");

pub const Token = struct {
    tag: Tag,
    loc: Loc,

    pub const Loc = struct {
        start: usize,
        end: usize,

        pub fn getLineColumn(loc: Loc, source: []const u8) LineColumn {
            const line = std.mem.count(u8, source[0..loc.end], "\n") + 1;
            const col = loc.end - if (line > 1)
                std.mem.lastIndexOfScalar(u8, source[0..loc.end], '\n').?
            else
                0;

            return .{ .line = line, .col = col };
        }

        pub const LineColumn = struct {
            line: usize,
            col: usize,
        };
    };

    pub const keywords: std.StaticStringMap(Tag) = .initComptime(.{
        .{ "and", .kw_and },
        .{ "break", .kw_break },
        .{ "do", .kw_do },
        .{ "else", .kw_else },
        .{ "elseif", .kw_elseif },
        .{ "end", .kw_end },
        .{ "false", .kw_false },
        .{ "for", .kw_for },
        .{ "function", .kw_function },
        .{ "goto", .kw_goto },
        .{ "if", .kw_if },
        .{ "in", .kw_in },
        .{ "local", .kw_local },
        .{ "nil", .kw_nil },
        .{ "not", .kw_not },
        .{ "or", .kw_or },
        .{ "repeat", .kw_repeat },
        .{ "return", .kw_return },
        .{ "then", .kw_then },
        .{ "true", .kw_true },
        .{ "until", .kw_until },
        .{ "while", .kw_while },
    });

    pub const Tag = enum {
        invalid,
        eof,
        string,
        char,
        number,
        identifier,

        plus,
        minus,
        star,
        slash,
        percent,
        caret,
        hash,
        ampersand,
        tilde,
        pipe,
        lt,
        gt,
        eq,
        lt2,
        gt2,
        slash2,
        eq2,
        tilde_eq,
        lt_eq,
        gt_eq,
        larrow,
        rarrow,
        equal,
        lparen,
        rparen,
        lbrace,
        rbrace,
        lbracket,
        rbracket,
        colon2,
        semicolon,
        colon,
        comma,
        dot,
        dot2,
        dot3,

        kw_and,
        kw_break,
        kw_do,
        kw_else,
        kw_elseif,
        kw_end,
        kw_false,
        kw_for,
        kw_function,
        kw_goto,
        kw_if,
        kw_in,
        kw_local,
        kw_nil,
        kw_not,
        kw_or,
        kw_repeat,
        kw_return,
        kw_then,
        kw_true,
        kw_until,
        kw_while,

        pub fn lexeme(tag: Tag) ?[]const u8 {
            return switch (tag) {
                .invalid,
                .eof,
                .string,
                .number,
                => null,

                .plus => "+",
                .minus => "-",
                .star => "*",
                .slash => "/",
                .percent => "%",
                .caret => "^",
                .hash => "#",
                .ampersand => "&",
                .tilde => "~",
                .pipe => "|",
                .lt2 => "<<",
                .gt2 => ">>",
                .slash2 => "//",
                .eq2 => "==",
                .tilde_eq => "~=",
                .lt_eq => "<=",
                .gt_eq => ">=",
                .larrow => "<",
                .rarrow => ">",
                .eq => "=",
                .lparen => "(",
                .rparen => ")",
                .lbrace => "{",
                .rbrace => "}",
                .lbracket => "[",
                .rbracket => "]",
                .colon2 => "::",
                .semicolon => ";",
                .colon => ":",
                .comma => ",",
                .dot => ".",
                .dot2 => "..",
                .dot3 => "...",

                .kw_and => "and",
                .kw_break => "break",
                .kw_do => "do",
                .kw_else => "else",
                .kw_elseif => "elseif",
                .kw_end => "end",
                .kw_false => "false",
                .kw_for => "for",
                .kw_function => "function",
                .kw_goto => "goto",
                .kw_if => "if",
                .kw_in => "in",
                .kw_local => "local",
                .kw_nil => "nil",
                .kw_not => "not",
                .kw_or => "or",
                .kw_repeat => "repeat",
                .kw_return => "return",
                .kw_then => "then",
                .kw_true => "true",
                .kw_until => "until",
                .kw_while => "while",
            };
        }
    };
};

pub const Tokenizer = struct {
    buffer: [:0]const u8,
    index: usize,

    pub fn tokenize(gpa: std.mem.Allocator, source: [:0]const u8) ![]Token {
        var tokens: std.ArrayListUnmanaged(Token) = .empty;
        defer tokens.deinit(gpa);

        var tokenizer = @This().init(source);
        while (true) {
            const tok = tokenizer.next();
            try tokens.append(gpa, tok);
            if (tok.tag == .eof) break;
        }

        return tokens.toOwnedSlice(gpa);
    }

    pub fn init(buffer: [:0]const u8) Tokenizer {
        return .{
            .buffer = buffer,
            .index = if (std.mem.startsWith(u8, buffer, "\xEF\xBB\xBF")) 3 else 0,
        };
    }

    const State = enum {
        start,
        invalid,
        expect_newline,
        line_comment,
        line_comment_start1,
        line_comment_start2,
        block_comment,
        block_comment_end1,

        int,
        int_exponent,
        int_period,
        float,
        float_exponent,

        string_literal,
        string_literal_backslash,
        char_literal,
        char_literal_backslash,
        identifier,

        slash,
        lt,
        gt,
        eq,
        tilde,
        colon,
        dot,
        dot2,
    };

    pub fn next(self: *Tokenizer) Token {
        var result: Token = .{
            .tag = undefined,
            .loc = .{
                .start = self.index,
                .end = undefined,
            },
        };

        state: switch (State.start) {
            .start => switch (self.buffer[self.index]) {
                0 => {
                    if (self.index == self.buffer.len) {
                        return .{
                            .tag = .eof,
                            .loc = .{
                                .start = self.index,
                                .end = self.index,
                            },
                        };
                    } else {
                        continue :state .invalid;
                    }
                },
                ' ', '\n', '\t', '\r' => {
                    self.index += 1;
                    result.loc.start = self.index;
                    continue :state .start;
                },
                '"' => {
                    result.tag = .string;
                    continue :state .string_literal;
                },
                '\'' => {
                    result.tag = .string; // lua doesn't have separate char quotations
                    continue :state .char_literal;
                },
                '+' => {
                    self.index += 1;
                    result.tag = .plus;
                },
                '-' => {
                    self.index += 1;
                    switch (self.buffer[self.index]) {
                        '-' => continue :state .line_comment_start1,
                        else => result.tag = .minus,
                    }
                },
                '*' => {
                    self.index += 1;
                    result.tag = .star;
                },
                '/' => {
                    result.tag = .slash;
                    continue :state .slash;
                },
                '%' => {
                    self.index += 1;
                    result.tag = .percent;
                },
                '^' => {
                    self.index += 1;
                    result.tag = .caret;
                },
                '#' => {
                    self.index += 1;
                    result.tag = .hash;
                },
                '&' => {
                    self.index += 1;
                    result.tag = .ampersand;
                },
                '|' => {
                    self.index += 1;
                    result.tag = .pipe;
                },
                '<' => {
                    result.tag = .lt;
                    continue :state .lt;
                },
                '>' => {
                    result.tag = .gt;
                    continue :state .gt;
                },
                '=' => {
                    result.tag = .eq;
                    continue :state .eq;
                },
                '~' => {
                    result.tag = .tilde;
                    continue :state .tilde;
                },
                '(' => {
                    self.index += 1;
                    result.tag = .lparen;
                },
                ')' => {
                    self.index += 1;
                    result.tag = .rparen;
                },
                '{' => {
                    self.index += 1;
                    result.tag = .lbrace;
                },
                '}' => {
                    self.index += 1;
                    result.tag = .rbrace;
                },
                '[' => {
                    self.index += 1;
                    result.tag = .lbracket;
                },
                ']' => {
                    self.index += 1;
                    result.tag = .rbracket;
                },
                ':' => {
                    result.tag = .colon;
                    continue :state .colon;
                },
                ';' => {
                    self.index += 1;
                    result.tag = .semicolon;
                },
                ',' => {
                    self.index += 1;
                    result.tag = .comma;
                },
                '.' => {
                    result.tag = .dot;
                    continue :state .dot;
                },

                '0'...'9' => {
                    result.tag = .number;
                    self.index += 1;
                    continue :state .int;
                },
                'a'...'z', 'A'...'Z', '_' => {
                    result.tag = .identifier;
                    continue :state .identifier;
                },
                else => continue :state .invalid,
            },
            .slash => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    '/' => {
                        self.index += 1;
                        result.tag = .slash2;
                    },
                    else => result.tag = .slash,
                }
            },
            .gt => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    '<' => {
                        self.index += 1;
                        result.tag = .gt2;
                    },
                    '=' => {
                        self.index += 1;
                        result.tag = .gt_eq;
                    },
                    else => result.tag = .gt,
                }
            },
            .lt => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    '>' => {
                        self.index += 1;
                        result.tag = .lt2;
                    },
                    '=' => {
                        self.index += 1;
                        result.tag = .lt_eq;
                    },
                    else => result.tag = .lt,
                }
            },
            .eq => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    '=' => {
                        self.index += 1;
                        result.tag = .eq2;
                    },
                    else => result.tag = .eq,
                }
            },
            .tilde => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    '=' => {
                        self.index += 1;
                        result.tag = .tilde_eq;
                    },
                    else => result.tag = .tilde,
                }
            },
            .colon => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    ':' => {
                        self.index += 1;
                        result.tag = .colon2;
                    },
                    else => result.tag = .colon,
                }
            },
            .dot => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    '.' => continue :state .dot2,
                    else => result.tag = .dot,
                }
            },
            .dot2 => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    '.' => {
                        self.index += 1;
                        result.tag = .dot3;
                    },
                    else => result.tag = .dot2,
                }
            },
            .expect_newline => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    0 => if (self.index == self.buffer.len) {
                        result.tag = .invalid;
                    } else {
                        continue :state .invalid;
                    },
                    '\n' => {
                        self.index += 1;
                        result.loc.start = self.index;
                        continue :state .start;
                    },
                    else => continue :state .invalid,
                }
            },
            .invalid => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    0 => if (self.index == self.buffer.len) {
                        result.tag = .invalid;
                    } else {
                        continue :state .invalid;
                    },
                    '\n' => result.tag = .invalid,
                    else => continue :state .invalid,
                }
            },
            .line_comment_start1 => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    0 => if (self.index != self.buffer.len) {
                        continue :state .invalid;
                    } else return .{
                        .tag = .eof,
                        .loc = .{
                            .start = self.index,
                            .end = self.index,
                        },
                    },
                    '[' => continue :state .line_comment_start2,
                    else => continue :state .line_comment,
                }
            },
            .line_comment_start2 => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    0 => if (self.index != self.buffer.len) {
                        continue :state .invalid;
                    } else return .{
                        .tag = .eof,
                        .loc = .{
                            .start = self.index,
                            .end = self.index,
                        },
                    },
                    '[' => continue :state .block_comment,
                    else => continue :state .line_comment,
                }
            },
            .line_comment => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    0 => if (self.index != self.buffer.len) {
                        continue :state .invalid;
                    } else return .{
                        .tag = .eof,
                        .loc = .{
                            .start = self.index,
                            .end = self.index,
                        },
                    },
                    '\n' => {
                        self.index += 1;
                        result.loc.start = self.index;
                        continue :state .start;
                    },
                    '\r' => continue :state .expect_newline,
                    0x01...0x09, 0x0b...0x0c, 0x0e...0x1f, 0x7f => {
                        continue :state .invalid;
                    },
                    else => continue :state .line_comment,
                }
            },
            .block_comment => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    0 => if (self.index == self.buffer.len) {
                        result.tag = .invalid;
                    } else {
                        continue :state .invalid;
                    },
                    ']' => continue :state .block_comment_end1,
                    0x01...0x09, 0x0b...0x0c, 0x0e...0x1f, 0x7f => {
                        continue :state .invalid;
                    },
                    else => continue :state .block_comment,
                }
            },
            .block_comment_end1 => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    0 => if (self.index == self.buffer.len) {
                        result.tag = .invalid;
                    } else {
                        continue :state .invalid;
                    },
                    ']' => continue :state .start,
                    0x01...0x09, 0x0b...0x0c, 0x0e...0x1f, 0x7f => {
                        continue :state .invalid;
                    },
                    else => continue :state .block_comment,
                }
            },
            .identifier => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    'a'...'z', 'A'...'Z', '_', '0'...'9' => continue :state .identifier,
                    else => {
                        const ident = self.buffer[result.loc.start..self.index];
                        if (Token.keywords.get(ident)) |tag| result.tag = tag;
                    },
                }
            },
            .string_literal => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    0 => {
                        if (self.index != self.buffer.len) {
                            continue :state .invalid;
                        } else {
                            result.tag = .invalid;
                        }
                    },
                    '\n' => result.tag = .invalid,
                    '\\' => continue :state .string_literal_backslash,
                    '"' => self.index += 1,
                    0x01...0x08, 0x0b...0x1f, 0x7f => {
                        continue :state .invalid;
                    },
                    else => continue :state .string_literal,
                }
            },
            .string_literal_backslash => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    0, '\n' => result.tag = .invalid,
                    else => continue :state .string_literal,
                }
            },
            .char_literal => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    0 => {
                        if (self.index != self.buffer.len) {
                            continue :state .invalid;
                        } else {
                            result.tag = .invalid;
                        }
                    },
                    '\n' => result.tag = .invalid,
                    '\\' => continue :state .char_literal_backslash,
                    '\'' => self.index += 1,
                    0x01...0x09, 0x0b...0x1f, 0x7f => {
                        continue :state .invalid;
                    },
                    else => continue :state .char_literal,
                }
            },
            .char_literal_backslash => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    0 => {
                        if (self.index != self.buffer.len) {
                            continue :state .invalid;
                        } else {
                            result.tag = .invalid;
                        }
                    },
                    '\n' => result.tag = .invalid,
                    0x01...0x09, 0x0b...0x1f, 0x7f => {
                        continue :state .invalid;
                    },
                    else => continue :state .char_literal,
                }
            },
            .int => switch (self.buffer[self.index]) {
                '.' => continue :state .int_period,
                '_', 'a'...'d', 'f'...'o', 'q'...'z', 'A'...'D', 'F'...'O', 'Q'...'Z', '0'...'9' => {
                    self.index += 1;
                    continue :state .int;
                },
                'e', 'E', 'p', 'P' => {
                    continue :state .int_exponent;
                },
                else => {},
            },
            .int_exponent => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    '-', '+' => {
                        self.index += 1;
                        continue :state .float;
                    },
                    else => continue :state .int,
                }
            },
            .int_period => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    '_', 'a'...'d', 'f'...'o', 'q'...'z', 'A'...'D', 'F'...'O', 'Q'...'Z', '0'...'9' => {
                        self.index += 1;
                        continue :state .float;
                    },
                    'e', 'E', 'p', 'P' => {
                        continue :state .float_exponent;
                    },
                    else => self.index -= 1,
                }
            },
            .float => switch (self.buffer[self.index]) {
                '_', 'a'...'d', 'f'...'o', 'q'...'z', 'A'...'D', 'F'...'O', 'Q'...'Z', '0'...'9' => {
                    self.index += 1;
                    continue :state .float;
                },
                'e', 'E', 'p', 'P' => {
                    continue :state .float_exponent;
                },
                else => {},
            },
            .float_exponent => {
                self.index += 1;
                switch (self.buffer[self.index]) {
                    '-', '+' => {
                        self.index += 1;
                        continue :state .float;
                    },
                    else => continue :state .float,
                }
            },
        }

        result.loc.end = self.index;
        return result;
    }
};
