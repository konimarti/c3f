C3F(1)

# NAME

*c3f* - a stable, fast, token-based formatter for C3

# SYNOPSIS

*c3f* [_OPTIONS_] [_PATH_ ...]++
*c3f* [_OPTIONS_] *-*

# DESCRIPTION

*c3f* formats C3 source files. A place that is unbalanced (a bracket still being typed) is
kept as written, so it is safe to run on a file while editing it. With *--verify*, every
result is also lexed again and compared, token by token, with the input.

A bracket that is never closed, and a raw string (backtick) or doc comment that is never
terminated, damage the file from there on. c3f picks it up again at the next line that
starts at column 0 with a top-level declaration (*fn*, *macro*, *struct*, *union*, *enum*,
*bitstruct*, *interface*, *faultdef*, *alias*, *typedef*, *const*, *constdef*, *constset*, *module*,
*import*, *extern*, *attrdef*, *attrmacro*) or with a doc comment (*<\**). The text from the error
to there is kept byte for byte as written, and nothing is inserted or changed; from there on the
file is formatted as usual. *$if* and the other *$* keywords do not count, as code may write
them flush left inside a function. Without such a line the rest of the file is kept. Each one is a
note on standard error with its line: *unclosed '{'*, *unterminated raw string* or *unterminated
doc comment*, followed by *kept as written up to line N* (*to the end of the file* if nothing is
picked up again). A block comment that runs to the end of the file is valid code (the rest of the
file is a comment): it is kept as written, without a note.

With one file and none of *-w*, *--check* and *--diff*, the formatted file is written to
standard output. With *-*, standard input is read and the result written to standard output.
For directories, every file ending in _.c3_, _.c3i_ and _.c3t_ below them is formatted;
hidden directories and those named _build_ or _lib_ are skipped, and links are not followed
(a file named on the command line is). Files are replaced atomically.

The code between the comments *// c3f off* and *// c3f on* is left untouched. A *// c3f off* at the end of a line of code leaves only that line untouched.

# OPTIONS

*-w*, *--write*
	Rewrite the files in place.

*--check*
	Write nothing; list the files that would change.

*--diff*
	Print a unified diff of the changes.

*--config* _file_
	Use this _.editorconfig_ instead of searching upward from each file.

*--set* _key_=_value_
	Set an option (see *CONFIGURATION*); repeatable, applied after _.editorconfig_.

*--print-config*
	Print the options in effect for the file and where each comes from.

*--stdin-filename* _path_
	With *-*, the path used to find _.editorconfig_ and in messages.

*--stdin*, *--stdout*, *--stdin-filepath* _path_
	The same as *-*, the default output (to standard output; it cannot be combined with *-w*,
	*--check*, *--diff* and *--print-config*) and *--stdin-filename*. They are the flags the
	C3 extension for VS Code passes to the formatter set in its _c3.format.path_ setting.

*--exclude* _glob_
	Skip matching paths; repeatable. A glob is matched against the path below the directory
	given, and against each part of it that starts after a _/_: _gen/\*_ skips
	_src/gen/a.c3_ as well.

*--verify*
	Lex each result again and compare it with the input, token by token. A place that
	differs is kept as written and the file is formatted again; it is a note on standard
	error (*could not be formatted safely*), and counts as a kept place for the exit status.
	Without this flag the result is written as produced. (Sorted imports, and the split
	strings and added braces of *wrap_rewrite*, are always checked before they are used.)

*--git-hook*
	Install a pre-commit hook in this git repository that rejects commits with unformatted
	C3 files. An existing hook is kept.

*-h*, *--help*
	Print the usage.

*--version*
	Print the version.

# CONFIGURATION

Options are read from _.editorconfig_ files: the nearest file wins, and _root = true_ stops
the search. The standard keys (*indent_style*, *indent_size*, *tab_width*, *end_of_line*,
*insert_final_newline*, *max_line_length*) are used as they are, and the keys beginning with
_c3f\__ are c3f's own. For example:

```
[*.{c3,c3i,c3t}]
indent_style = tab
max_line_length = 100
c3f_line_breaks = wrap
```

Values are given with their default first.

*c3f_style* = strict | stdlib | knr
	A preset, applied before the other options, which override it. *strict* is the default:
	*stdlib* with the spacing made uniform where the standard library itself varies: _Foo\* p_,
	padded initializer braces, tight slices. *stdlib* is the style of the C3 standard library
	as written. *knr* uses K&R braces, also for functions, and *} else {*. Import sorting is
	not part of a preset (see *c3f_sort_imports*).

*indent_style* = tab | space
	Indent with tabs or spaces.

*indent_size* = 4
	1 to 16, or _tab_ (the value of *tab_width*). The width of one level with spaces.

*tab_width* = 4
	1 to 16. The width of a tab, for aligning and for the line length.

*end_of_line* = keep | lf | crlf
	The line ending. *keep* uses the file's own.

*insert_final_newline* = true | false
	End the file with a line break.

*max_line_length* = off
	*off*, or 1 to 10000. The column limit used by wrapping and alignment.

*c3f_line_breaks* = keep | wrap | wrap_rewrite | reflow
	What *c3f* may do with line breaks. It needs a *max_line_length*. *keep* never
	moves them; *wrap* breaks the statements that have a line over the limit; *reflow*
	also lays out again every statement that spans several lines, so a break made by hand
	is joined if the statement fits on one line. A statement on one line that fits is
	never touched. *wrap_rewrite* is *wrap*, and in addition:
	- a string literal that still runs past the limit is written as several literals,
	which the compiler joins: "a b c" becomes "a " "b c". It cuts after a space if it can,
	never inside an escape sequence, a UTF-8 character or a *printf* conversion, and not in
	an attribute, an *assert* or a compile-time directive. The value of every piece is
	checked to be the original's.
	- the single statement after an *if*, *else*, *while*, *for* or *foreach* without braces
	that is too long for its line gets braces and a line of its own (*c3c* does not accept the
	statement of an *if* on the line after it, so it could only be broken inside). Bodies that
	start with another *if*, a loop, a *switch* or a *defer* are left as they are.
	Only this option changes more than whitespace.

*c3f_brace_style* = allman | knr | linux
	Where the opening brace goes. *linux* is *knr* with the braces of functions on their
	own line.

*c3f_else_style* = follow | own_line | same_line
	Where *else* goes: *follow* the brace style, on its own line, or after *}*.

*c3f_while_style* = keep | own_line | same_line
	Where the *while* of a *do* loop goes: as written, on its own line, or after the *}*.

*c3f_one_line_blocks* = keep | expand
	Keep a block written on one line, or put its statements on lines of their own. *expand* also
	breaks the line after every *;* that ends a statement (not in the header of a *for* or *$for*,
	and not before a comment), and after the *}* of a block. In a compile-time block the header,
	*$else* and *$endif* (and the other end keywords) stand alone on their lines; the body of a
	*$case* or *case* on the line of its label stays, as does a single *if (x) return;*. A
	multi-line initializer starts its elements on the line after its *{*, and its *}* goes on a
	line of its own after a trailing comma; an initializer on one line is not touched.
	The body of a *struct*, *union*, *enum*, *constdef*, *bitstruct* or *interface* written on
	one line is written on several, one member or enum value per line, and so is a *faultdef*
	with more than one member. The braces of an empty body are placed as the brace style says
	(Allman: *fn void f()* and *{}* on the next line; K&R: *{}* on the line); the *{}* stays
	together, and a lambda keeps its braces where they are.

*c3f_case_indent* = indent | flush
	Indent *case* under *switch*, or put it in the same column.

*c3f_case_continuation* = align | indent
	The lines below a case body that starts on the label's line: aligned under the body (the
	*strict* default), or one level below the label (the *stdlib* and *knr* default).

*c3f_compile_time_indent* = indent | keep | flush
	The contents of *$if*, *$switch* and *$foreach* blocks: indented (the default), as written,
	or at the level of the directive.

*c3f_continuation* = keep | indent | align
	How the lines of a broken statement are continued: as written, one more level, or
	aligned under the opening bracket.

*c3f_spacing* = strict | stdlib
	Where the standard library writes both forms (about 0.2% of its spacing), *stdlib*
	keeps what was written and *strict* always writes the more common one.

*c3f_space_after_cast* = false | true
	A space after a cast: _(int)x_ or _(int) x_.

*c3f_pointer_style* = type | keep | name
	Write _Foo\* p_ (*type*) or _Foo \*p_ (*name*).

*c3f_space_inside_brackets* = keep | false | true
	Spaces inside _[ ]_: _a[i]_ (*false*) or _a[ i ]_ (*true*). Parentheses are not touched.

*c3f_space_inside_braces* = keep | false | true
	Spaces inside the braces of an initializer list: _{1, 2}_ (*false*) or _{ 1, 2 }_
	(*true*). The braces of blocks and bodies are not touched. With *keep*, *c3f_spacing* =
	*strict* pads them (_{ 1, 2 }_).

*c3f_max_blank_lines* = 2
	0 to 100. More blank lines in a row are cut to this number.

*c3f_trim_block_blanks* = true | false
	Remove blank lines after an opening and before a closing brace.

*c3f_compile_time_body* = line | keep
	The body of a *$if*, *$else*, *$for*, *$foreach*, *$case* or *$default* that is written on the header's line.
	*line* starts it on a line of its own, and starts the *$endif*, *$endfor*, *$endforeach* and *$endswitch*
	on theirs (the *strict* default); *keep* leaves them as written (the *stdlib* default).

*c3f_top_level_decls* = line | keep | blank
	How top-level declarations (not those inside a block) are separated. *line* starts each one on
	its own line, after the *}* of a block or body or the *;* of a statement (the *strict* default).
	*keep* leaves the layout as written (the *stdlib* default). *blank* puts exactly one blank line
	between declarations. The old name *c3f_blank_lines_between_decls* is still accepted, with *1*
	meaning *blank*.

*c3f_align* = keep | decls | off
	Align the names, _=_ and _=>_ of consecutive lines (*decls*), keep the alignment as
	written (*keep*), or remove it (*off*).

*c3f_align_comments* = keep | always | off
	The same for trailing comments. The spaces and tabs at the end of a _//_ comment are
	always removed.

*c3f_trailing_comment_spaces* = keep
	*keep*, or 1 to 16. The spaces before a trailing _//_ comment.

*c3f_magic_comma* = true | false
	A trailing comma keeps one item per line when wrapping.

*c3f_wrap_lists* = fill | one_per_line
	How a list that has to wrap is laid out. *fill* puts as many items on each line as fit.
	*one_per_line* puts each item on a line of its own and the closing bracket on a line of its
	own, as a trailing comma does (*c3f_magic_comma*), but adds no comma. It applies to the lists
	with at least one comma between brackets: the arguments of a call, the parameters of a
	function, the elements of an initializer list. A list that fits on its line stays on it, also
	inside a list that is broken; a list inside a list on one line is on one line. A single
	argument, a parenthesized expression, the header of a loop and the lists of generic arguments,
	indexes and attributes are not lists in this sense. It needs *c3f_line_breaks* other than
	*keep* and a *max_line_length*.

*c3f_soft_max_line_length* = 0
	0 to 10000. A second, soft limit for wrapping: every column past it costs
	*c3f_wrap_cost_soft*, so a line is broken earlier than *max_line_length* if that is cheaper.
	0 is not a switch: it puts the limit at column 0, so every column costs the same and
	the line breaks stay where *max_line_length* puts them. With *c3f_line_breaks* = *reflow*,
	a statement written on one line is left alone when this is 0 and laid out again otherwise.

*c3f_wrap_cost_hard* = 100
	The cost of a column past *max_line_length*.

*c3f_wrap_cost_soft* = 0.05
	The cost of a column past *c3f_soft_max_line_length*.

*c3f_wrap_cost_break* = 2
	The cost of a line break.

*c3f_wrap_max_tokens* = 2000
	0 to 10000. Statements of more tokens are not wrapped.

*c3f_sort_imports* = off | lines | lists | all | split
	Reorder imports. *lines* sorts the statements of a run (no blank line between them),
	*lists* the modules inside one statement, *all* both, and *split* also writes one module
	per statement (a statement with a comment is only sorted). Off by default, in every
	style: sorting is opt-in.

# EXIT STATUS

*0*
	Success.

*1*
	*--check* found files that would change.

*2*
	Usage or I/O error.

*3*
	*--check* found a place it kept as written. With *-w*, *--diff* or when printing the
	result, that is a success (exit status 0), with the notes on standard error.

# EXAMPLES

Format a project in place:

```
c3f -w src/
```

Fail a CI job if anything is not formatted:

```
c3f --check .
```

Format in an editor, with the path used for _.editorconfig_:

```
c3f --stdin-filename src/main.c3 -
```

# FILES

_.editorconfig_
	The options, found by searching upward from each file.

# SEE ALSO

*c3c*(1), https://editorconfig.org

# AUTHOR

c3f was written by Koni Marti <koni.marti@gmail.com>.
