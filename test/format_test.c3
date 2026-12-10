module c3f_test;
import c3f, std::collections::list, std::io;

<* Tests run inside the runner's temporary scope; tmem results live until the test ends. *>
fn String fmt_with(String src, Config* cfg)
{
	FormatResult r = c3f::format(tmem, src, cfg, verify: true);
	return r.text;
}

fn void spacing() @test
{
	check("fn void f()\n{\n\tint a=b+c*2;\n\tfoo( a ,b );\n}\n",
	      "fn void f()\n{\n\tint a = b + c * 2;\n\tfoo(a, b);\n}\n");
	check("fn void f()\n{\n\tif(x) return;\n\twhile(y) y--;\n}\n",
	      "fn void f()\n{\n\tif (x) return;\n\twhile (y) y--;\n}\n");
	check("fn void f()\n{\n\tx = -1;\n\ty = a - b;\n\tz = *p;\n\tw = (int)v;\n}\n",
	      "fn void f()\n{\n\tx = -1;\n\ty = a - b;\n\tz = *p;\n\tw = (int)v;\n}\n");
	// `&&temp` is the address of a temporary: a prefix operator, not a logical and
	check("fn void f()\n{\n\tfoo(&& t, a &&& &u);\n\tx = c ? && a : && b;\n\ty = {&& a, && b};\n\tz = a ||&& b;\n\tw = a&&b;\n}\n",
	      "fn void f()\n{\n\tfoo(&&t, a &&& &u);\n\tx = c ? &&a : &&b;\n\ty = { &&a, &&b };\n\tz = a || &&b;\n\tw = a && b;\n}\n");
}

fn void indentation() @test
{
	check("fn void f()\n{\n        int x;\n  if (x)\n  {\n  return;\n  }\n}\n",
	      "fn void f()\n{\n\tint x;\n\tif (x)\n\t{\n\t\treturn;\n\t}\n}\n");
	check("struct Foo\n{\nint a;\n    int b;\n}\n", "struct Foo\n{\n\tint a;\n\tint b;\n}\n");
	check("enum Color\n{\nRED,\n  GREEN,\n}\n", "enum Color\n{\n\tRED,\n\tGREEN,\n}\n");
}

fn void continuation_lines_keep_their_extra_indent() @test
{
	check("fn void f()\n{\n    foo(a,\n        b);\n}\n", "fn void f()\n{\n\tfoo(a,\n\t\tb);\n}\n");
	check("fn void f()\n{\n\tfoo(a,\n\t    b);\n}\n", "fn void f()\n{\n\tfoo(a,\n\t    b);\n}\n");
}

fn void switch_and_case() @test
{
	check("fn void f()\n{\nswitch (x)\n{\ncase 1:\nfoo();\ndefault:\nbar();\n}\n}\n",
	      "fn void f()\n{\n\tswitch (x)\n\t{\n\t\tcase 1:\n\t\t\tfoo();\n\t\tdefault:\n\t\t\tbar();\n\t}\n}\n");
	check("fn void f()\n{\n\tswitch (x)\n\t{\n\t\tcase 1:\n\t\t{\n\t\t\tfoo();\n\t\t}\n\t}\n}\n",
	      "fn void f()\n{\n\tswitch (x)\n\t{\n\t\tcase 1:\n\t\t{\n\t\t\tfoo();\n\t\t}\n\t}\n}\n");
}

fn void case_continuation_align() @test
{
	Config cfg = c3f::defaults();
	check("fn void f()\n{\n\tswitch (x)\n\t{\n\t\tcase 22: foo(a,\n\t\tb);\n\t\tbar();\n\t\tcase 3: // c\n\t\tbar();\n\t}\n}\n",
	      "fn void f()\n{\n\tswitch (x)\n\t{\n\t\tcase 22: foo(a,\n\t\t         b);\n\t\t         bar();\n\t\tcase 3: // c\n\t\t\tbar();\n\t}\n}\n", &cfg);
	// the stdlib preset: one level below the label
	Config stdlib = c3f::defaults();
	assert(@ok(stdlib.set("c3f_style", "stdlib")));
	check("fn void f()\n{\n\tswitch (x)\n\t{\n\t\tcase 22: foo();\n\t\tbar();\n\t}\n}\n",
	      "fn void f()\n{\n\tswitch (x)\n\t{\n\t\tcase 22: foo();\n\t\t\tbar();\n\t}\n}\n", &stdlib);
	// what the source indents past the body is kept
	String deeper = "fn void f()\n{\n\tswitch (x)\n\t{\n\t\tcase 5: foo(a,\n\t\t        b,\n\t\t\t\t   c);\n\t}\n}\n";
	check(deeper, "fn void f()\n{\n\tswitch (x)\n\t{\n\t\tcase 5: foo(a,\n\t\t        b,\n\t\t           c);\n\t}\n}\n", &cfg);
}

fn void compile_time_blocks() @test
{
	check("fn void f()\n{\n\t$if FOO:\n\t\tbar();\n\t$else\n\t\tbaz();\n\t$endif\n}\n",
	      "fn void f()\n{\n\t$if FOO:\n\t\tbar();\n\t$else\n\t\tbaz();\n\t$endif\n}\n");
	check("fn void f()\n{\n\t$for var $i = 0; $i < 3; $i++:\n\t\tbar($i);\n\t$endfor\n}\n",
	      "fn void f()\n{\n\t$for var $i = 0; $i < 3; $i++:\n\t\tbar($i);\n\t$endfor\n}\n");
	// under keep, a directive at column 0 inside a block stays there and adds no level
	Config keep = c3f::defaults();
	assert(@ok(keep.set("c3f_compile_time_indent", "keep")));
	check("fn void f()\n{\n$if FOO:\n\tbar();\n$endif\n}\n", "fn void f()\n{\n$if FOO:\n\tbar();\n$endif\n}\n", &keep);
}

fn void braces() @test
{
	check("fn void f() {\n\tif (x) {\n\t\ty();\n\t} else {\n\t\tz();\n\t}\n}\n",
	      "fn void f()\n{\n\tif (x)\n\t{\n\t\ty();\n\t}\n\telse\n\t{\n\t\tz();\n\t}\n}\n");
	Config knr = c3f::defaults();
	assert(@ok(knr.set("c3f_style", "knr")));
	check("fn void f()\n{\n\tif (x)\n\t{\n\t\ty();\n\t}\n\telse\n\t{\n\t\tz();\n\t}\n}\n",
	      "fn void f() {\n\tif (x) {\n\t\ty();\n\t} else {\n\t\tz();\n\t}\n}\n", &knr);
	// one-line blocks, initializers and lambdas stay as they are
	check("fn void f()\n{\n\tif (x) { return; }\n\tFoo a = {\n\t\t.x = 1,\n\t};\n}\n",
	      "fn void f()\n{\n\tif (x) { return; }\n\tFoo a = {\n\t\t.x = 1,\n\t};\n}\n");
}

fn void blank_lines() @test
{
	check("fn void f()\n{\n\n\tx();\n\n\n\n\ty();\n\n}\n", "fn void f()\n{\n\tx();\n\n\n\ty();\n}\n");
	check("\n\nmodule foo;   \n", "module foo;\n");
}

fn void comments_are_untouched() @test
{
	check("fn void f()\n{\n  // a comment\n\tx(); /* inline */   // trailing\n}\n",
	      "fn void f()\n{\n\t// a comment\n\tx(); /* inline */   // trailing\n}\n");
	// a contract's inner lines move with its first line
	check("struct S\n{\n    <*\n     doc\n    *>\n    int a;\n}\n", "struct S\n{\n\t<*\n\t doc\n\t*>\n\tint a;\n}\n");
}

fn void alignment_survives_reindentation() @test
{
	check("struct S\n{\n    int    a;   // one\n    double b;   // two\n}\n",
	      "struct S\n{\n\tint    a;   // one\n\tdouble b;   // two\n}\n");
	check("fn void f()\n{\n\tx    = 1;\n\tlong = 2;\n}\n", "fn void f()\n{\n\tx    = 1;\n\tlong = 2;\n}\n");
}

fn void off_regions() @test
{
	check("fn void f()\n{\n// c3f off\n  int   a=1;\n// c3f on\n  int b=2;\n}\n",
	      "fn void f()\n{\n\t// c3f off\n  int   a=1;\n// c3f on\n\tint b = 2;\n}\n");
	// an `off` that ends a line of code keeps only that line
	check("fn void f()\n{\n  foo( 1,2 );  // c3f off\n  int c=3;\n}\n",
	      "fn void f()\n{\n  foo( 1,2 );  // c3f off\n\tint c = 3;\n}\n");
}

fn void guards() @test
{
	// removing the space would make one token
	check("fn void f()\n{\n\tx = a - -b;\n\ty = - -z;\n}\n", "fn void f()\n{\n\tx = a - -b;\n\ty = - -z;\n}\n");
}

fn void damaged_code_is_kept() @test
{
	// the unclosed '(' keeps the rest of the file as written; the part before it is formatted
	check("fn void f()\n{\n    int a=1;\n    foo(  1,\n}\n", "fn void f()\n{\n\tint a = 1;\n\tfoo(  1,\n}\n");
	// and says so: the note names the line of the bracket
	Config d = c3f::defaults();
	FormatResult r = c3f::format(tmem, "fn void f()\n{\n\tfoo(1,\n}\nfn void g() {}\n", &d, verify: true);
	assert(r.fallback);
	assert(r.notes.len() == 1 && r.notes[0].line == 3);
	r = c3f::format(tmem, "fn void f()\n{\n\tfoo(1);\n}\n", &d, verify: true);
	assert(!r.fallback);
}

fn void line_endings() @test
{
	check("fn void f()\r\n{\r\n  x();\r\n}\r\n", "fn void f()\r\n{\r\n\tx();\r\n}\r\n");
	Config lf = c3f::defaults();
	assert(@ok(lf.set("end_of_line", "lf")));
	check("fn void f()\r\n{\r\n  x();\r\n}\r\n", "fn void f()\n{\n\tx();\n}\n", &lf);
}

fn void options() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("indent_style", "space")));
	assert(@ok(c.set("indent_size", "2")));
	check("fn void f()\n{\n\tif (x)\n\t{\n\t\ty();\n\t}\n}\n", "fn void f()\n{\n  if (x)\n  {\n    y();\n  }\n}\n", &c);
	c = c3f::defaults();
	assert(@ok(c.set("c3f_space_after_cast", "true")));
	check("fn void f()\n{\n\tw = (int)v;\n}\n", "fn void f()\n{\n\tw = (int) v;\n}\n", &c);
	c = c3f::defaults();
	assert(@ok(c.set("c3f_pointer_style", "type")));
	check("fn void f(Foo *p)\n{\n\tBar *q = null;\n}\n", "fn void f(Foo* p)\n{\n\tBar* q = null;\n}\n", &c);
	c = c3f::defaults();
	assert(@ok(c.set("c3f_max_blank_lines", "1")));
	check("module x;\n\n\n\nint y;\n", "module x;\n\nint y;\n", &c);
	c = c3f::defaults();
	assert(@ok(c.set("c3f_align", "off")));
	check("int    a = 1;\n", "int a = 1;\n", &c);
}

fn void config_errors() @test
{
	Config c = c3f::defaults();
	assert(@catch(c.set("c3f_nonsense", "1")) == c3f::UNKNOWN_KEY);
	assert(@catch(c.set("c3f_brace_style", "sideways")) == c3f::BAD_VALUE);
	assert(@catch(c.set("tab_width", "0")) == c3f::BAD_VALUE);
	assert(@ok(c.set("max_line_length", "off")));
}

fn void glob() @test
{
	assert(c3f::glob_match("*.c3", "foo.c3"));
	assert(!c3f::glob_match("*.c3", "dir/foo.c3"));
	assert(c3f::glob_match("**.c3", "dir/foo.c3"));
	assert(c3f::glob_match("*.{c3,c3i}", "foo.c3i"));
	assert(c3f::glob_match("src/[ab]?.c3", "src/b1.c3"));
	assert(!c3f::glob_match("[!a]*", "abc"));
	assert(c3f::glob_match("{src,test}/**/*.{c3,c3i}", "test/a/b.c3i"));
	assert(!c3f::glob_match("{src,test}/*.c3", "lib/a.c3"));
	assert(c3f::glob_match("a\\*b", "a*b") && !c3f::glob_match("a\\*b", "axb"));
	// many stars against a long name that does not match: no exponential backtracking
	assert(!c3f::glob_match("*a*a*a*a*a*a*a*a*a*a*a*a*b", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"));
}

fn void paths() @test
{
	// POSIX and Windows paths, for the .editorconfig and git searches
	assert(c3f::absolute("/x/./y/../z.c3") == "/x/z.c3");
	assert(c3f::absolute("C:\\a\\b\\..\\c.c3") == "C:/a/c.c3");
	assert(c3f::parent_dir("/x/y") == "/x" && c3f::parent_dir("/x") == "/" && c3f::parent_dir("/") == "/");
	assert(c3f::parent_dir("C:/a/b") == "C:/a" && c3f::parent_dir("C:/a") == "C:/" && c3f::parent_dir("C:/") == "C:/");
	assert(c3f::is_root("/") && c3f::is_root("C:/") && !c3f::is_root("C:/a"));
	assert(c3f::join_path("C:/", ".git") == "C:/.git" && c3f::join_path("/x", ".git") == "/x/.git");
}

fn void diff() @test
{
	assert(c3f::unified_diff(tmem, "x", "a\nb\n", "a\nb\n") == "");
	assert(c3f::unified_diff(tmem, "x", "a\nb\nc\n", "a\nB\nc\n") == "--- a/x\n+++ b/x\n@@ -1,3 +1,3 @@\n a\n-b\n+B\n c\n");
}

fn void decl_alignment() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("c3f_align", "decls")));
	check("struct S\n{\n\tint a;\n\tdouble bb;\n}\n", "struct S\n{\n\tint    a;\n\tdouble bb;\n}\n", &c);
	check("fn void f()\n{\n\tx = 1;\n\tlonger = 2;\n}\n", "fn void f()\n{\n\tx      = 1;\n\tlonger = 2;\n}\n", &c);
}

fn void blocks_generics_and_comments() @test
{
	// function bodies after @inline, a generic signature or a user attribute are blocks
	check("fn void f() @inline {\n\tx();\n}\n", "fn void f() @inline\n{\n\tx();\n}\n");
	check("fn void f(Type x) <Type> {\n\tx();\n}\n", "fn void f(Type x) <Type>\n{\n\tx();\n}\n");
	// generic arguments with or without a space
	check("fn void f()\n{\n\tfoo {Type }(a);\n}\n", "fn void f()\n{\n\tfoo{Type}(a);\n}\n");
	// a comment after '{' still opens the block
	check("fn void f()\n{\nif (x) { // c\nfoo();\n}\n}\n", "fn void f()\n{\n\tif (x)\n\t{ // c\n\t\tfoo();\n\t}\n}\n");
	// tokens that merely share a column are not aligned
	check("fn int  foo() {\n return x;\n}\n", "fn int  foo()\n{\n\treturn x;\n}\n");
	// expanding one-line blocks also moves the else
	Config c = c3f::defaults();
	assert(@ok(c.set("c3f_one_line_blocks", "expand")));
	check("fn void f()\n{\n\tif (c) { a(); } else { b(); }\n}\n",
	      "fn void f()\n{\n\tif (c)\n\t{\n\t\ta();\n\t}\n\telse\n\t{\n\t\tb();\n\t}\n}\n", &c);
	// indent_size = tab follows tab_width, whatever the order
	c = c3f::defaults();
	assert(@ok(c.set("indent_size", "tab")));
	assert(@ok(c.set("tab_width", "8")));
	c.finish();
	assert(c.indent_size == 8);
	// a missing final newline shows in the diff
	assert(c3f::unified_diff(tmem, "x", "a", "a\n") == "--- a/x\n+++ b/x\n@@ -1,1 +1,1 @@\n-a\n\\ No newline at end of file\n+a\n");
}

fn void trailing_comments_and_compile_time_headers() @test
{
	// continuation lines of a compile-time header stay put
	check("fn void f()\n{\n\t$if $defined(a) ||| $defined(\n\t\tb):\n\t\tx();\n\t$endif\n}\n",
	      "fn void f()\n{\n\t$if $defined(a) ||| $defined(\n\t\tb):\n\t\tx();\n\t$endif\n}\n");
	// trailing comments on consecutive lines share a column
	Config c = c3f::defaults();
	assert(@ok(c.set("c3f_align_comments", "always")));
	check("fn void f()\n{\n\tint a; // first\n\tint bbbbb; // second\n}\n", "fn void f()\n{\n\tint a;     // first\n\tint bbbbb; // second\n}\n", &c);
}

fn void linux_braces_trailing_comments_and_arrows() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("c3f_brace_style", "linux")));
	// function bodies on their own line, every other block K&R
	check("struct S\n{\n\tint a;\n}\nfn void f() {\n\tif (x)\n\t{\n\t\ty();\n\t}\n\telse\n\t{\n\t\tz();\n\t}\n}\n",
	      "struct S {\n\tint a;\n}\nfn void f()\n{\n\tif (x) {\n\t\ty();\n\t} else {\n\t\tz();\n\t}\n}\n", &c);
	c = c3f::defaults();
	assert(@ok(c.set("c3f_trailing_comment_spaces", "2")));
	check("fn void f()\n{\n\ty(); // one\n\tz();    // two\n}\n", "fn void f()\n{\n\ty();  // one\n\tz();  // two\n}\n", &c);
	c = c3f::defaults();
	assert(@ok(c.set("c3f_align", "decls")));
	check("fn int g() => 1;\nfn int longer_name() => 2;\n", "fn int g()           => 1;\nfn int longer_name() => 2;\n", &c);
}

fn void ternary_and_slice_colons() @test
{
	Config stdlib_cfg = c3f::defaults();
	assert(@ok(stdlib_cfg.set("c3f_style", "stdlib")));
	// a ternary's ':' is spaced in every mode; labels, named arguments and slices are not ternaries
	String src = "fn void f()\n{\n\tx = a ? x.y: e;\n\ty = foo(n: 1);\n\tswitch (q)\n\t{\n\t\tcase 1: w = t ? (b ? c : d) : z;\n\t}\n\tv = s[1 : 2];\n}\n";
	check(src, "fn void f()\n{\n\tx = a ? x.y : e;\n\ty = foo(n: 1);\n\tswitch (q)\n\t{\n\t\tcase 1: w = t ? (b ? c : d) : z;\n\t}\n\tv = s[1 : 2];\n}\n", &stdlib_cfg);
	// strict also makes slices tight
	Config c = c3f::defaults();
	check(src, "fn void f()\n{\n\tx = a ? x.y : e;\n\ty = foo(n: 1);\n\tswitch (q)\n\t{\n\t\tcase 1: w = t ? (b ? c : d) : z;\n\t}\n\tv = s[1:2];\n}\n", &c);
}

fn void strict_mode() @test
{
	Config c = c3f::defaults();
	// a statement after a control header, `$assert`'s message, pointers before a type name,
	// generic arguments (also as a return type), one-line bodies
	check("fn List{ int } f()\n{\n\tforeach (&o : x) *o = 1;\n\tif (a)(void)b;\n\t$assert X: \"m\";\n}\nfn Tok *Fmt.tok(&self) => null;\nstruct G {int a; }\n",
	      "fn List{int} f()\n{\n\tforeach (&o : x) *o = 1;\n\tif (a) (void)b;\n\t$assert X : \"m\";\n}\nfn Tok* Fmt.tok(&self) => null;\nstruct G { int a; }\n", &c);
}

fn void padding_colons_and_import_runs() @test
{
	Config stdlib_cfg = c3f::defaults();
	assert(@ok(stdlib_cfg.set("c3f_style", "stdlib")));
	// the inside of a one-line block or initializer is padded alike on both ends
	check("fn void f() {int a=1; }\nfn void g() { int a;}\nfn void h() {int a;}\nint[2] x = { 1, 2};\n",
	      "fn void f() { int a = 1; }\nfn void g() { int a; }\nfn void h() {int a;}\nint[2] x = { 1, 2 };\n", &stdlib_cfg);
	// in every style: label and header colons are tight, prefix operators open statements
	// after blocks, comments and `$endif`
	String src = "fn void f()\n{\n\tswitch (x)\n\t{\n\t\tcase a.b :\n\t\t\tbreak;\n\t}\n\t$if X :\n\t\ty();\n\t$endif\n\t*p = 1;\n\tif (q)\n\t{\n\t\tz();\n\t}\n\t/* c */\n\t*s = 2;\n}\n";
	String want = "fn void f()\n{\n\tswitch (x)\n\t{\n\t\tcase a.b:\n\t\t\tbreak;\n\t}\n\t$if X:\n\t\ty();\n\t$endif\n\t*p = 1;\n\tif (q)\n\t{\n\t\tz();\n\t}\n\t/* c */\n\t*s = 2;\n}\n";
	check(src, want, &stdlib_cfg);
	Config c = c3f::defaults();
	check(src, want, &c);
	// strict: a tie in a narrow context falls back to the broader one; function types are tight
	check("fn void f()\n{\n\tvar $r = $$h(@sprintf(\"%s\", $x, $i));\n}\nalias P = fn Eb (int a);\n",
	      "fn void f()\n{\n\tvar $r = $$h(@sprintf(\"%s\", $x, $i));\n}\nalias P = fn Eb(int a);\n", &c);
}

fn void import_sorting() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("c3f_sort_imports", "all")));
	// runs are sorted on their own; comments and attributes move with their statement
	check("module x;\n// io\nimport std::io;\nimport std::collections::list, std::collections::map @public; // c\n\nimport zeta, alpha;\nimport beta;\n",
	      "module x;\nimport std::collections::list, std::collections::map @public; // c\n// io\nimport std::io;\n\nimport alpha, zeta;\nimport beta;\n", &c);
	assert(c3f::compare_paths("std::io", "std::io::file") < 0);
	assert(c3f::compare_paths("std::io::file", "std::math") < 0);
	assert(c3f::compare_paths("a", "a") == 0);
	c = c3f::defaults();
	check("module x;\nimport b;\nimport a;\n", "module x;\nimport b;\nimport a;\n", &c);   // off by default
}

fn void import_sorting_edge_cases() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("c3f_sort_imports", "lines")));
	// only statements on lines of their own are sorted
	check("module x;\nimport ppp; /* c */ import ooo;\nimport bbb;\nimport aaa; // a\n",
	      "module x;\nimport ppp; /* c */ import ooo;\nimport aaa; // a\nimport bbb;\n", &c);
}

fn void wrapping() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("max_line_length", "40")));
	assert(@ok(c.set("c3f_line_breaks", "wrap")));
	check("fn void f()\n{\n\tint r = compute(first_argument, second_argument);\n\tshort(a);\n}\n",
	      "fn void f()\n{\n\tint r = compute(first_argument,\n\t\tsecond_argument);\n\tshort(a);\n}\n", &c);
	check("fn void f()\n{\n\tif (alpha_condition && beta_condition || gamma) return;\n}\n",
	      "fn void f()\n{\n\tif (alpha_condition\n\t\t&& beta_condition\n\t\t|| gamma) return;\n}\n", &c);
	// a wrapped initializer item stays where the next run puts it
	c = c3f::defaults();
	assert(@ok(c.set("max_line_length", "50")));
	assert(@ok(c.set("c3f_line_breaks", "reflow")));
	check("fn void f()\n{\n\tFoo x = { .alpha = compute_value(1, 2), .beta = other_value(3) };\n}\n",
	      "fn void f()\n{\n\tFoo x = { .alpha = compute_value(1, 2),\n\t\t.beta = other_value(3) };\n}\n", &c);
	// the arguments see the text glued after them; a macro call breaks like a call, an attribute stays whole
	c = c3f::defaults();
	assert(@ok(c.set("max_line_length", "60")));
	assert(@ok(c.set("c3f_line_breaks", "wrap")));
	check("fn void f()\n{\n\tif (spawn_actions(&actions, stdoutfd[1], libc::STDOUT_FD)) return FAILED_TO_OPEN~;\n"
	      "\treturn @atomic_exchange(ptr, value, AtomicOrdering.RELAXED, $alignment);\n}\n"
	      "extern fn int get_path(WString name, ulong len, Char16* buffer) @cname(\"GetPath\");\n",
	      "fn void f()\n{\n\tif (spawn_actions(&actions, stdoutfd[1],\n\t\tlibc::STDOUT_FD)) return FAILED_TO_OPEN~;\n"
	      "\treturn @atomic_exchange(ptr, value,\n\t\tAtomicOrdering.RELAXED, $alignment);\n}\n"
	      "extern fn int get_path(WString name, ulong len,\n\tChar16* buffer) @cname(\"GetPath\");\n", &c);
}

fn void question_marks_control_headers_and_crlf() @test
{
	Config d = c3f::defaults();
	assert(@ok(d.set("c3f_style", "stdlib")));
	Config strict = c3f::defaults();
	// a ternary '?' after ']' is spaced like any other (not the '?' of `int[]?`)
	check("fn void f()\n{\n\tx = a[i]?b:c;\n\tint[]? z = g();\n}\n", "fn void f()\n{\n\tx = a[i] ? b : c;\n\tint[]? z = g();\n}\n", &strict);
	// ... and the '?' of an optional return type stays tight, whatever follows in the file
	check("fn sz? Foo.peek(&self)\n{\n\treturn 0;\n}\nfn void g()\n{\n\tx = c ? a : b;\n}\n",
	      "fn sz? Foo.peek(&self)\n{\n\treturn 0;\n}\nfn void g()\n{\n\tx = c ? a : b;\n}\n", &strict);
	// the statement after a control header starts on the header's line, also when wrapping
	Config w = c3f::defaults();
	assert(@ok(w.set("max_line_length", "60")));
	assert(@ok(w.set("c3f_line_breaks", "wrap")));
	String src = "fn void f()\n{\n\tif (s - buf == 1 && (y || p > 0 || flags_hash_value)) *s++ = 1;\n}\n";
	check(src, "fn void f()\n{\n\tif (s - buf == 1\n\t\t&& (y || p > 0 || flags_hash_value)) *s++ = 1;\n}\n", &w);
	// a '\r' that c3c would drop keeps the whole file
	FormatResult r = c3f::format(tmem, "fn void f(){int x = 1; // c\rx = 2;}\n", &d, verify: true);
	assert(r.fallback && !r.changed && r.notes.len() == 1);
	// notes are made once, about the input, even when wrapping runs again
	r = c3f::format(tmem, "fn void f()\n{\n\tint x = (1;\n}\n", &w, verify: true);
	assert(r.fallback && r.notes.len() == 1 && r.notes[0].line == 3);
	// a stray closer keeps only the span around it
	check("fn void f()\n{\n\tint x = 3 ];\n}\nfn void g(){int z=3;}\n", "fn void f()\n{\n\tint x = 3 ];\n}\nfn void g() {int z = 3;}\n", &d);
	// a binary operator that starts a wrapped line keeps its space: `* b` is no `*p`
	check("fn void f()\n{\n\tx = a\n\t\t*b;\n\t*p = 1;\n}\n", "fn void f()\n{\n\tx = a\n\t\t* b;\n\t*p = 1;\n}\n");
	// control headers are spaced in every style, as the stdlib writes them
	check("fn void f()\n{\n\tforeach(i,p:list) x();\n\tforeach_r(p:list) x();\n\tif(a) b();\n}\n",
	      "fn void f()\n{\n\tforeach (i, p : list) x();\n\tforeach_r (p : list) x();\n\tif (a) b();\n}\n");
	// a rejected value leaves the option as it was
	Config c = c3f::defaults();
	assert(@catch(c.set("tab_width", "0")));
	assert(@catch(c.set("indent_size", "99")));
	assert(c.tab_width == d.tab_width && c.indent_size == d.indent_size);
	// a comment above an import list does not stop the list from being sorted
	Config l = c3f::defaults();
	assert(@ok(l.set("c3f_sort_imports", "lists")));
	check("module t;\n// c\nimport std::z, std::y;\n", "module t;\n// c\nimport std::y, std::z;\n", &l);
}

fn void ternaries_compile_time_and_operators() @test
{
	Config d = c3f::defaults();
	Config knr = c3f::defaults();
	assert(@ok(knr.set("c3f_style", "knr")));
	Config expand = c3f::defaults();
	assert(@ok(expand.set("c3f_style", "stdlib")));
	assert(@ok(expand.set("c3f_one_line_blocks", "expand")));
	// ternaries are paired like brackets: a '?' inside generic arguments or before an initializer
	check("fn void f()\n{\n\tList{int?} z = c?List{int?}{}:w;\n}\n", "fn void f()\n{\n\tList{int?} z = c ? List{int?}{} : w;\n}\n");
	// the ':' of `$assert`, also after a ternary, and an optional type before it stays tight
	check("fn int? f() {}\n$assert a ? b : c:\"m\";\n$assert x:\"m\";\n", "fn int? f() {}\n$assert a ? b : c : \"m\";\n$assert x : \"m\";\n");
	// `(Type){ … }` is a value, not a block: it is not expanded, and a block brace gets its space
	check("fn void f()\n{\n\ty = a * (int[<2>]){ 1, 2 };\n}\n", "fn void f()\n{\n\ty = a * (int[<2>]){ 1, 2 };\n}\n", &expand);
	check("fn void f() {\n\twhile (i < mid){\n\t\ti++;\n\t}\n}\n", "fn void f() {\n\twhile (i < mid) {\n\t\ti++;\n\t}\n}\n", &knr);
	// broken code (as in the middle of an edit) formats the same way the second time
	stable("@d{|(())\n}");
	stable("{\n/*\n*/v\no}");
	stable("{\n$if}$endif\nF");
	stable("@e{$if\n;}");
	stable("\t$switch\n\t}\n($endswitch", "c3f_brace_style", "linux");
	stable("1\n\t/*\n*/i/*\nc");
	stable("e\n $foreach\n\t s$endforeach");
	stable("c\n /*\n*/$for\nr$endfor");
	stable("t\n/*\n*/[e\n]", "c3f_continuation", "align");
	stable("struct:h\n{\n}", "c3f_style", "knr");
	stable("$if{\ni}\nr$endif", "c3f_brace_style", "linux");
}

fn void operators_top_level_blank_lines_and_wrapping() @test
{
	// an operator before a prefix operator is spaced on both sides
	check("fn void f()\n{\n\tx=-1;\n\tok=a==-1;\n\tb=!c;\n\tp=*q;\n}\n", "fn void f()\n{\n\tx = -1;\n\tok = a == -1;\n\tb = !c;\n\tp = *q;\n}\n");
	// a blank line after each top-level body, not inside one
	Config d = c3f::defaults();
	assert(@ok(d.set("c3f_top_level_decls", "blank")));
	check("fn void f()\n{\n\tif (x)\n\t{\n\t}\n\treturn;\n}\nint x;\n", "fn void f()\n{\n\tif (x)\n\t{}\n\treturn;\n}\n\nint x;\n", &d);
	// values that make no sense are rejected
	Config c = c3f::defaults();
	assert(@catch(c.set("c3f_wrap_cost_hard", "nan")));
	assert(@catch(c.set("c3f_trailing_comment_spaces", "0")));
}

fn void wrapping_counts_the_indentation_it_writes() @test
{
	// a line broken inside a `{ … }` item is two levels deeper: the layout must see that
	String src = "fn void f()\n{\n\tFoo x = { .alpha = compute_value_one + compute_value_two + compute_three, .beta = other_value_here + more_stuff_more };\n}\n";
	for (int limit = 44; limit <= 47; limit++)
	{
		Config c = c3f::defaults();
		assert(@ok(c.set("max_line_length", string::tformat("%d", limit))));
		assert(@ok(c.set("c3f_line_breaks", "reflow")));
		String got = fmt_with(src, &c);
		foreach (line : got.tsplit("\n")) assert(c3f::text_width(line, 0, 4) <= limit, "%d: %s", limit, line);
		assert(fmt_with(got, &c) == got);
	}
}

fn void later_wrap_passes_settle() @test
{
	// a pass that wraps nothing may still re-indent what was wrapped (tab and align continuations)
	String call = "fn void f()\n{\n\tx = aaaa(bbbbbbbbbbbbbbbb, cccccccccccccccccccccccccccccccc, dddddddddd(eeeeeeeeeeeeeeee, ffffffffffffffff, gggggggggggggggg, hhhhhhhhhhhhhh));\n}\n";
	stable_with(call, { "max_line_length", "50", "c3f_line_breaks", "wrap", "c3f_continuation", "indent" });
	stable_with(call, { "max_line_length", "60", "c3f_line_breaks", "wrap", "c3f_continuation", "align" });
	// an aligned gap before a name does not move the continuation lines that align after its '('
	stable_with("fn int\tget_value(char r,\n\tint b)\n{\n\treturn 1;\n}\n", { "c3f_continuation", "align" });
	// an aligned line that opens a bracket continued below keeps its place (the continuation was put under it)
	stable_with("fn void f()\n{\n\tp[i,j]    = 1;\n\tvalue     = call(a,\n\t                 b);\n}\n", { "c3f_continuation", "align" });
	// a compile-time header over two lines: the body is judged by the line after its ':'
	check("fn void f()\n{\n\t$if $a &&\n $b:\n\t\tfoo();\n\t$endif\n}\n", "fn void f()\n{\n\t$if $a &&\n\t$b:\n\t\tfoo();\n\t$endif\n}\n");
	stable_with("fn void f()\n{\n\t$if $a &&\n $b:\n\t\tfoo();\n\t$endif\n}\n", { "c3f_continuation", "indent" });
	// several statements on one line are not wrapped (each pass would settle only one more)
	stable_with("const Foo A = { 0x4c5c32ff, 0xbb9d, 0x43b0, x\"b5b42d72e54eaaa4\" };  const Foo B = { 0xb7bede81, 0xdf94, 0x4682, x\"a7d857a52620b86f\" };  const Foo C = { 0xA63293E8, 0x664E, 0x48DB, x\"A079DF759E0509F7\" };\n",
		{ "max_line_length", "40", "c3f_line_breaks", "wrap" });
}

fn void calls_imports_comments_and_contracts() @test
{
	// a binary operator after a call is spaced, and a prefix operator after a binary one is tight
	check("fn void f()\n{\n\tw = f(x)*-1;\n\ty = a * -b;\n}\n", "fn void f()\n{\n\tw = f(x) * -1;\n\ty = a * -b;\n}\n");
	// an import still being written does not take the code after it along when sorting
	Config l = c3f::defaults();
	assert(@ok(l.set("c3f_sort_imports", "all")));
	check("module m;\nimport zzz;\nimport aaa\nfn void f()\n{\n\tint a, b;\n}\n", "module m;\nimport zzz;\nimport aaa\nfn void f()\n{\n\tint a, b;\n}\n", &l);
	// code after a comment that follows '{' still opens the block
	check("fn void f() { /* a */ int x;\n    z();\n}\n", "fn void f()\n{\n\t/* a */ int x;\n\tz();\n}\n");
	// the line breaks inside comments follow end_of_line
	Config lf = c3f::defaults();
	assert(@ok(lf.set("end_of_line", "lf")));
	check("/* a\r\n b */\r\nint x;\r\n", "/* a\n b */\nint x;\n", &lf);
}

fn void contracts_blocks_and_alignment_continuations() @test
{
	// a string in a contract's code may hold the contract's end: c3c reads on, so it is kept
	String contract = "<*\n @require x > 0 : \"need x *\x3e 0 (got a=b)\"\n*>\nfn int f(int x) => x;\n";
	check(contract, contract);
	// labelled loops and switches, `defer (catch e)` and `excuse` are blocks and bodies
	Config knr = c3f::defaults();
	assert(@ok(knr.set("c3f_style", "knr")));
	check("fn void g(int n)\n{\n\twhile OUTER: (n > 0)\n\t{\n\t\tn--;\n\t}\n\tswitch SW: (n)\n\t{\n\t\tcase 1:\n\t\t\tbreak SW;\n\t}\n}\n",
	      "fn void g(int n) {\n\twhile OUTER: (n > 0) {\n\t\tn--;\n\t}\n\tswitch SW: (n) {\n\t\tcase 1:\n\t\t\tbreak SW;\n\t}\n}\n", &knr);
	check("fn void g()\n{\n\tdefer (catch e)\n\t{\n\t\tx();\n\t}\n}\n", "fn void g() {\n\tdefer (catch e) {\n\t\tx();\n\t}\n}\n", &knr);
	// a bare block is not joined onto the statement before it
	check("fn void g()\n{\n\tint a = 1;\n\t{\n\t\tx();\n\t}\n}\n", "fn void g() {\n\tint a = 1;\n\t{\n\t\tx();\n\t}\n}\n", &knr);
	Config strict = c3f::defaults();
	check("excuse{A, B}\nexcuse {C, D}\n", "excuse { A, B }\nexcuse { C, D }\n", &strict);
	// align continuations do not follow a trailing comment after the opener (aligning moves it)
	stable_with("fn void f()\n{\n\tmain(            //\n\t     a: \"x\", //\n\t     b: 30\n\t     );\n}\n",
		{ "c3f_continuation", "align", "c3f_align_comments", "always" });
}

fn void comparisons_casts_and_declaration_alignment() @test
{
	Config strict = c3f::defaults();
	// '<' and '>' are binary operators (but not the generic parameters of a declaration)
	check("fn void f()\n{\n\tx = a <b;\n\ty = c> d;\n}\nstruct Foo <T> { int a; }\n", "fn void f()\n{\n\tx = a < b;\n\ty = c > d;\n}\nstruct Foo <T> { int a; }\n");
	// a prefix operator before a type name is tight; braces after a name hug it on both sides
	check("fn void f()\n{\n\ty = -Foo.x;\n\tz = *Foo{}.t();\n\talias Y = Bar{n };\n}\n", "fn void f()\n{\n\ty = -Foo.x;\n\tz = *Foo{}.t();\n\talias Y = Bar{n};\n}\n");
	// strict: a compound literal hugs its type
	check("fn void f()\n{\n\tx = (Foo) { 1 };\n}\n", "fn void f()\n{\n\tx = (Foo){ 1 };\n}\n", &strict);
	// a cast is not broken inside its parentheses
	Config w = c3f::defaults();
	assert(@ok(w.set("max_line_length", "40")));
	assert(@ok(w.set("c3f_line_breaks", "reflow")));
	String cast = fmt_with("fn void f()\n{\n\tx = compute_something_long((int)another_long_function_name(a, b));\n}\n", &w);
	assert(cast.contains("(int)another_long_function_name"), "%s", cast);
	// aligned declarations keep a '*' with its name
	Config decls = c3f::defaults();
	assert(@ok(decls.set("c3f_style", "stdlib")));
	assert(@ok(decls.set("c3f_align", "decls")));
	check("struct S\n{\n\tNode *first;\n\tint count;\n\tchar **argv;\n}\n", "struct S\n{\n\tNode  *first;\n\tint    count;\n\tchar **argv;\n}\n", &decls);
	// import sorting leaves the comments that open the file on top
	Config sorted = c3f::defaults();
	assert(@ok(sorted.set("c3f_sort_imports", "lines")));
	check("// header\nimport std::io;\nimport std::a;\n", "// header\nimport std::a;\nimport std::io;\n", &sorted);
}

fn void wrapping_prefers_the_operator_to_the_opener() @test
{
	// the outer operator is the place to break, not the '(' of its second operand
	Config w = c3f::defaults();
	assert(@ok(w.set("max_line_length", "80")));
	assert(@ok(w.set("c3f_line_breaks", "wrap")));
	check("fn ulong f(ulong w)\n{\n\treturn ((w << 4) & (ulong)0xFFF0FFF0FFF0FFF0ULL) | ((w >> 12) & (ulong)0x000F000F000F000FULL);\n}\n",
	      "fn ulong f(ulong w)\n{\n\treturn ((w << 4) & (ulong)0xFFF0FFF0FFF0FFF0ULL)\n\t\t| ((w >> 12) & (ulong)0x000F000F000F000FULL);\n}\n", &w);
}

fn void lambdas_casts_and_comparisons() @test
{
	Config knr = c3f::defaults();
	assert(@ok(knr.set("c3f_style", "knr")));
	assert(@ok(knr.set("c3f_one_line_blocks", "expand")));
	// a ternary arm may hold a lambda: its '?' is still open at the lambda's block
	check("fn void f()\n{\n\ty = a ? fn void() { z(); } :null;\n}\n", "fn void f()\n{\n\ty = a ? fn void() { z(); } : null;\n}\n");
	// a contract that c3c reads past a string holding its closer is kept, also with CRLF line endings
	Config crlf = c3f::defaults();
	assert(@ok(crlf.set("end_of_line", "crlf")));
	check("module m;\r\n<*\r\n @param x : \"a *\x3e b\"\r\n*\x3e\r\nfn void f(int x) {\r\n}\r\n",
	      "module m;\r\n<*\r\n @param x : \"a *\x3e b\"\r\n*\x3e\r\nfn void f(int x)\r\n{}\r\n", &crlf);
	// a cast after a control header is a cast: what follows is a prefix operator, not a product
	Config wrap = c3f::defaults();
	assert(@ok(wrap.set("max_line_length", "50")));
	assert(@ok(wrap.set("c3f_line_breaks", "wrap")));
	check("fn void f()\n{\n\tif (x) (int)*p = 1;\n}\n", "fn void f()\n{\n\tif (x) (int)*p = 1;\n}\n", &wrap);
	// a lambda returning an optional keeps its brace on the line when its block is expanded
	Config expand = c3f::defaults();
	assert(@ok(expand.set("c3f_style", "stdlib")));
	assert(@ok(expand.set("c3f_one_line_blocks", "expand")));
	check("fn void f()\n{\n\tvar cb = fn int?(int x) { return x; };\n}\n", "fn void f()\n{\n\tvar cb = fn int?(int x) {\n\t\treturn x;\n\t};\n}\n", &expand);
	check("fn void f()\n{\n\ty = a * (Foo){1,2}.x;\n}\n", "fn void f() {\n\ty = a * (Foo){1, 2}.x;\n}\n", &knr);
	// '<' and '>' between operands are spaced like the other comparisons
	check("fn void f()\n{\n\tx = a.b() <c> d;\n}\n", "fn void f()\n{\n\tx = a.b() < c > d;\n}\n");
	// equal imports keep their order (and their comments)
	Config sorted = c3f::defaults();
	assert(@ok(sorted.set("c3f_sort_imports", "lines")));
	check("import b; // b\nimport a; // one\nimport a; // two\n", "import a; // one\nimport a; // two\nimport b; // b\n", &sorted);
	// several statements on one line are left alone (each wrap pass would only settle one more)
	Config w = c3f::defaults();
	assert(@ok(w.set("max_line_length", "40")));
	assert(@ok(w.set("c3f_line_breaks", "wrap")));
	String one_line = "const Foo A = { 0x4c5c32ff, 0xbb9d };  const Foo B = { 0xb7bede81, 0xdf94 };  const Foo C = { 0xA63293E8, 0x664E };  const Foo D = { 0x18989B1D, 0x99B5 };\n";
	assert(!fmt_with(one_line, &w).contains("\n\t"), "%s", fmt_with(one_line, &w));
}

const char[*] README = $embed("../README.md");

<* The text of the next ```c3 block of the README from `*from` on; moves `*from` past it. *>
fn String readme_block(sz* from) @local
{
	String doc = (String)README[..];
	sz start = doc[*from..].index_of("```c3\n")!! + *from + 6;
	sz end = doc[start..].index_of("```")!! + start;
	*from = end + 3;
	return doc[start:end - start];
}

fn void the_readme_example_is_what_c3f_prints() @test
{
	// the first two ```c3 blocks of the README are the input and the output of its example
	sz at = 0;
	String input = readme_block(&at);
	String want = readme_block(&at);
	Config c = c3f::defaults();
	assert(@ok(c.set("max_line_length", "72")));
	assert(@ok(c.set("c3f_line_breaks", "wrap")));
	check(input, want, &c);
}

fn void a_lone_underscore_is_spaced_like_a_name() @test
{
	Config c = c3f::defaults();
	check("fn void f(){ foo(a,_); foo(_,a); x=_; int _=3; y=b[_]+_; foreach(_,x:y){} }\n",
	      "fn void f() { foo(a, _); foo(_, a); x = _; int _ = 3; y = b[_] + _; foreach (_, x : y) {} }\n", &c);
}

fn void wrap_rewrite_splits_a_long_literal_at_spaces() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("max_line_length", "40")));
	assert(@ok(c.set("c3f_line_breaks", "wrap_rewrite")));
	String src = "fn void f()\n{\n\tString s = \"one two three four five six seven eight nine ten\";\n}\n";
	check(src, "fn void f()\n{\n\tString s =\n\t\t\"one two three four five \"\n\t\t\"six seven eight nine ten\";\n}\n", &c);
	// plain wrap never splits a literal
	assert(@ok(c.set("c3f_line_breaks", "wrap")));
	check(src, "fn void f()\n{\n\tString s =\n\t\t\"one two three four five six seven eight nine ten\";\n}\n", &c);
}

fn void wrap_rewrite_keeps_escapes_conversions_and_utf8_whole() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("max_line_length", "30")));
	assert(@ok(c.set("c3f_line_breaks", "wrap_rewrite")));
	// the only places to cut are inside a `%08x`, a `\x41`, a `\n` and a two-byte character
	String src = "fn void f()\n{\n\tx = \"aaaaaaaa%08xbbbbbbbb\\x41cccccccc\\ndddddd\xC3\xA9\xC3\xA9eeeeeeee\";\n}\n";
	String got = fmt_with(src, &c);
	foreach (piece : got.tsplit("\n"))
	{
		assert(!piece.contains("%\"") && !piece.contains("%0\"") && !piece.contains("%08\""), "split a conversion: %s", got);
		assert(!piece.contains("\\\"") && !piece.contains("\\x\"") && !piece.contains("\\x4\""), "split an escape: %s", got);
	}
	assert(got.contains("%08x") && got.contains("\\x41") && got.contains("\\n") && got.contains("\xC3\xA9\xC3\xA9"));
	assert(fmt_with(got, &c) == got);
}

fn void wrap_rewrite_leaves_assert_attributes_and_messages_alone() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("max_line_length", "30")));
	assert(@ok(c.set("c3f_line_breaks", "wrap_rewrite")));
	String assertion = "fn void f()\n{\n\tassert(x == \"aaaa bbbb cccc dddd eeee ffff gggg\");\n}\n";
	String attr = "fn void f() @export(\"aaaa_bbbb cccc dddd eeee ffff gggg\") {}\n";
	assert(!fmt_with(assertion, &c).contains("\"\n"));
	assert(!fmt_with(attr, &c).contains("\"\n"));
}

fn void a_comment_at_the_end_of_a_line_is_not_part_of_its_length() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("max_line_length", "30")));
	assert(@ok(c.set("c3f_line_breaks", "wrap")));
	// the code fits: a long comment does not make the line too long
	String fits = "fn void f()\n{\n\tfoo(a, b); // a comment that runs far past the limit of the line\n}\n";
	check(fits, fits, &c);
	// the code does not: it is wrapped and the comment stays after its last line
	check("fn void f()\n{\n\tfoo(aaaaaaaaaaaa, bbbbbbbbbbbb, cccccccccccc); // note\n}\n",
	      "fn void f()\n{\n\tfoo(aaaaaaaaaaaa,\n\t\tbbbbbbbbbbbb,\n\t\tcccccccccccc); // note\n}\n", &c);
}

fn void wrap_rewrite_braces_a_body_that_is_too_long_for_its_line() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("max_line_length", "40")));
	assert(@ok(c.set("c3f_line_breaks", "wrap_rewrite")));
	check("fn int f()\n{\n\tif (!is_lf(self.peek())) return INVALID_NEWLINE~;\n}\n",
	      "fn int f()\n{\n\tif (!is_lf(self.peek()))\n\t{\n\t\treturn INVALID_NEWLINE~;\n\t}\n}\n", &c);
	// the other values only wrap
	Config w = c3f::defaults();
	assert(@ok(w.set("max_line_length", "40")));
	assert(@ok(w.set("c3f_line_breaks", "wrap")));
	assert(!fmt_with("fn int f()\n{\n\tif (!is_lf(self.peek())) return INVALID_NEWLINE~;\n}\n", &w).contains("{\n\t\treturn"));
}

fn void wrap_rewrite_leaves_short_nested_and_deferred_bodies_alone() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("max_line_length", "40")));
	assert(@ok(c.set("c3f_line_breaks", "wrap_rewrite")));
	// fits; an `else if` chain and a nested `if` (a dangling else); a defer belongs to the block around it
	check("fn void f()\n{\n\tif (x) return;\n}\n", "fn void f()\n{\n\tif (x) return;\n}\n", &c);
	String nested = "fn void f()\n{\n\tif (aaaaaaaaaaaa) if (bbbbbbbbbbbbbbbb) cccccccccccccccc();\n}\n";
	assert(!fmt_with(nested, &c).contains("{\n\t\tif"));
	String deferred = "fn void f()\n{\n\tif (aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa) defer free(p);\n}\n";
	assert(!fmt_with(deferred, &c).contains("{\n\t\tdefer"));
}

fn void wrap_rewrite_keeps_a_comment_after_the_body_on_its_line() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("max_line_length", "40")));
	assert(@ok(c.set("c3f_line_breaks", "wrap_rewrite")));
	check("fn int f()\n{\n\tif (!is_lf(self.peek())) return INVALID_NEWLINE~; // why\n}\n",
	      "fn int f()\n{\n\tif (!is_lf(self.peek()))\n\t{\n\t\treturn INVALID_NEWLINE~; // why\n\t}\n}\n", &c);
}

fn void strict_pads_initializer_braces() @test
{
	Config strict = c3f::defaults();
	// strict pads initializer braces, in every shape the learned table alone left lopsided
	check("Foo a = {};\nFoo b = {1};\nFoo c = {{1, 2}, {3}};\nFoo d = {.x = {1}, .y = 2};\nFoo e = {&x, &y};\nx = a[ i ];\n",
	      "Foo a = {};\nFoo b = { 1 };\nFoo c = { { 1, 2 }, { 3 } };\nFoo d = { .x = { 1 }, .y = 2 };\nFoo e = { &x, &y };\nx = a[i];\n", &strict);
	// ... unless the padding is set explicitly
	Config tight = strict;
	assert(@ok(tight.set("c3f_space_inside_braces", "false")));
	check("Foo c = { { 1, 2 }, { 3 } };\n", "Foo c = {{1, 2}, {3}};\n", &tight);
}

fn void variadics_and_type_declaration_lists() @test
{
	Config strict = c3f::defaults();
	// `Type... name` hugs the ellipsis in both styles; a splat and `args...` stay as they are
	Config d = c3f::defaults();
	String variadics_in = "fn void a(int ...x, int * ... p, Foo ... r, String fmt, args...);\nfn void b() { c(a, ...arr, ...); }\n";
	String variadics_out = "fn void a(int... x, int*... p, Foo... r, String fmt, args...);\nfn void b() { c(a, ...arr, ...); }\n";
	check(variadics_in, variadics_out, &d);
	check(variadics_in, variadics_out, &strict);
	// the list after a type declaration's name is spaced off it; a function type stays tight
	String list_in = "struct Socket(InStream, OutStream) { int x; }\ntypedef Nano(Printable) = long;\nenum Opt : char(CInt value) { A }\ntypedef Fn = fn Bar(int);\n";
	String list_out = "struct Socket (InStream, OutStream) { int x; }\ntypedef Nano (Printable) = long;\nenum Opt : char (CInt value) { A }\ntypedef Fn = fn Bar(int);\n";
	check(list_in, list_out, &d);
	check(list_in, list_out, &strict);
}

fn void multi_line_faultdef_members_are_indented() @test
{
	// one level, whatever the source had, in every continuation mode; a one-line faultdef is untouched
	String want = "faultdef\n\tALREADY_EXISTS,\n\tBUSY;\nfaultdef A, B;\nfn void f() {}\n";
	String[] sources = { "faultdef\nALREADY_EXISTS,\nBUSY;\nfaultdef A,B;\nfn void f(){}\n", "faultdef\n\t\tALREADY_EXISTS,\n  BUSY;\nfaultdef A, B;\nfn void f() {}\n" };
	foreach (src : sources)
	{
		foreach (mode : (String[]){ "keep", "indent", "align" })
		{
			Config c = c3f::defaults();
			assert(@ok(c.set("c3f_continuation", mode)));
			check(src, want, &c);
		}
	}
	// a comment between the members goes in with them
	check("faultdef X,\n// a comment\nY;\n", "faultdef X,\n\t// a comment\n\tY;\n");
}

fn void strict_sorts_imports() @test
{
	Config c = c3f::defaults();
	check("import std::math, std::io;\nimport std::core;\nimport a::b;\n", "import std::math, std::io;\nimport std::core;\nimport a::b;\n", &c);
	assert(@ok(c.set("c3f_sort_imports", "all")));
	check("import std::math, std::io;\nimport std::core;\nimport a::b;\n", "import a::b;\nimport std::core;\nimport std::io, std::math;\n", &c);
	assert(@ok(c.set("c3f_sort_imports", "off")));
	check("import std::math;\nimport std::io;\n", "import std::math;\nimport std::io;\n", &c);
}

fn void split_writes_one_module_per_import() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("c3f_sort_imports", "split")));
	check("import std::math, std::io @public;\nimport a::b;\n", "import a::b;\nimport std::io @public;\nimport std::math;\n", &c);
	check("import b, a; // x\nimport c;\n", "import a, b; // x\nimport c;\n", &c);
	check("import b, a;\r\nimport c;\r\n", "import a;\r\nimport b;\r\nimport c;\r\n", &c);
}

<* The man page must describe every option, with every value the option takes. *>
fn void a_pointer_after_a_type_suffix_stays_tight() @test
{
	String src = "fn void f(List{int}[2]*? c)\n{\n\tchar[8]*? buf;\n\tfloat[<4>]*? vec = (char[8]*?)p;\n\tList{int}[2]* d;\n"
		"\tx = v[3] * k;\n\ty = w[<2>] * 3;\n\tz = arr[i] * b ?: 0;\n}\n";
	check(src, src);
	Config name = c3f::defaults();
	assert(@ok(name.set("c3f_pointer_style", "name")));
	check("fn void f()\n{\n\tchar[8]*? buf;\n\tx = v[3] * k;\n}\n", "fn void f()\n{\n\tchar[8]*? buf;\n\tx = v[3] * k;\n}\n", &name);
	check("fn void f()\n{\n\tList{int}[2]* d;\n}\n", "fn void f()\n{\n\tList{int}[2] *d;\n}\n", &name);
	// a comment before the bracket does not hide the type
	check("fn void f()\n{\n\tchar /*c*/ [8]*? p;\n}\n", "fn void f()\n{\n\tchar /*c*/ [8]*? p;\n}\n");
	// a spaced source is made tight, under every pointer style
	String loose = "fn void f()\n{\n\tuint [8] * ? buf;\n\tfloat [< 4 >] * ? vec;\n}\n";
	String tight = "fn void f()\n{\n\tuint[8]*? buf;\n\tfloat[<4>]*? vec;\n}\n";
	check(loose, tight);
	check(loose, tight, &name);
	Config strict = c3f::defaults();
	check(loose, tight, &strict);
}

fn void lines_inside_an_initializer_opened_on_the_first_line_are_indented() @test
{
	String want = "fn void f()\n{\n\tint[3][*] grid = { { 7, 8 },\n\t\t{ 9, 10 },\n\t\t{ 11, 12 },\n\t};\n"
		"\tFoo w = { .a = 1,\n\t\t.b = 2 };\n\tfoo({ 1,\n\t\t2 });\n}\n"
		"int[2][*] tab = { { 1, 2 },\n\t{ 3, 4 },\n};\n";
	String src = "fn void f()\n{\n\tint[3][*] grid = { { 7, 8 },\n\t{ 9, 10 },\n\t{ 11, 12 },\n\t};\n"
		"\tFoo w = { .a = 1,\n\t.b = 2 };\n\tfoo({ 1,\n\t2 });\n}\n"
		"int[2][*] tab = { { 1, 2 },\n{ 3, 4 },\n};\n";
	check(src, want);
	check(want, want);
	Config knr = c3f::defaults();
	assert(@ok(knr.set("c3f_style", "knr")));
	check("fn void f()\n{\n\tint[3][*] grid = { { 7, 8 },\n\t{ 9, 10 },\n\t};\n}\n",
	      "fn void f() {\n\tint[3][*] grid = { { 7, 8 },\n\t\t{ 9, 10 },\n\t};\n}\n", &knr);
	Config strict = c3f::defaults();
	check("fn void f()\n{\n\tint[3][*] grid = {{ 7, 8 },\n\t{ 9, 10 },\n\t};\n}\n",
	      "fn void f()\n{\n\tint[3][*] grid = { { 7, 8 },\n\t\t{ 9, 10 },\n\t};\n}\n", &strict);
}

fn void expand_puts_every_statement_on_its_own_line() @test
{
	Config expand = c3f::defaults();
	assert(@ok(expand.set("c3f_style", "stdlib")));
	assert(@ok(expand.set("c3f_one_line_blocks", "expand")));
	check("module m;\nconst int A = 1; const int B = 2;\nfn void f(int n)\n{\n\tint a = 1; int b = 2; // both\n"
		"\tfor (int i = 0; i < n; i++) { a++; b++; }\n\tfor (;;) break;\n\tif (a) return;\n\tif (a) b = 1; else b = 2;\n"
		"\tif (a) { b = 1; } c = 2;\n}\n",
	      "module m;\nconst int A = 1;\nconst int B = 2;\nfn void f(int n)\n{\n\tint a = 1;\n\tint b = 2; // both\n"
		"\tfor (int i = 0; i < n; i++)\n\t{\n\t\ta++;\n\t\tb++;\n\t}\n\tfor (;;) break;\n\tif (a) return;\n"
		"\tif (a) b = 1;\n\telse b = 2;\n\tif (a)\n\t{\n\t\tb = 1;\n\t}\n\tc = 2;\n}\n", &expand);
	// a case body on the line of its label stays; a second statement goes on a line of its own
	check("fn void f(int a)\n{\n\tswitch (a)\n\t{\n\t\tcase 1: foo();\n\t\tcase 2: foo(); bar();\n\t}\n}\n",
	      "fn void f(int a)\n{\n\tswitch (a)\n\t{\n\t\tcase 1: foo();\n\t\tcase 2: foo();\n\t\t\tbar();\n\t}\n}\n", &expand);
	// the default keeps statements together
	check("fn void f()\n{\n\ta = 1; b = 2;\n\tif (x) { y = 1; }\n}\n", "fn void f()\n{\n\ta = 1; b = 2;\n\tif (x) { y = 1; }\n}\n");
}

fn void expand_puts_compile_time_blocks_on_lines_of_their_own() @test
{
	Config expand = c3f::defaults();
	assert(@ok(expand.set("c3f_style", "stdlib")));
	assert(@ok(expand.set("c3f_one_line_blocks", "expand")));
	assert(@ok(expand.set("c3f_compile_time_indent", "keep")));
	check("fn void f()\n{\n\t$for var $i = 0; $i < 3; $i++: bar($i); baz(); $endfor x = 1;\n\t$if A: foo(); $else bar(); $endif\n"
		"\t$switch (a): $case 1: foo(); $default: bar(); $endswitch\n}\n",
	      "fn void f()\n{\n\t$for var $i = 0; $i < 3; $i++:\n\tbar($i);\n\tbaz();\n\t$endfor\n\tx = 1;\n\t$if A:\n\tfoo();\n\t$else\n\tbar();\n\t$endif\n"
		"\t$switch (a):\n\t$case 1: foo();\n\t$default: bar();\n\t$endswitch\n}\n", &expand);
	assert(@ok(expand.set("c3f_compile_time_indent", "indent")));
	check("fn void f()\n{\n\t$if A: foo(); $else bar(); $endif\n}\n",
	      "fn void f()\n{\n\t$if A:\n\t\tfoo();\n\t$else\n\t\tbar();\n\t$endif\n}\n", &expand);
}

fn void expand_starts_a_multi_line_initializer_on_its_own_line() @test
{
	Config expand = c3f::defaults();
	assert(@ok(expand.set("c3f_style", "stdlib")));
	assert(@ok(expand.set("c3f_one_line_blocks", "expand")));
	check("fn void f()\n{\n\tint[3][*] grid = { { 7, 8 },\n\t{ 9, 10 },\n\t{ 11, 12 },\n\t};\n\tint[2][*] pair = { { 1, 2 },\n\t\t{ 3, 4 } };\n"
		"\tint[] z = { 1, 2, };\n}\n",
	      "fn void f()\n{\n\tint[3][*] grid = {\n\t\t{ 7, 8 },\n\t\t{ 9, 10 },\n\t\t{ 11, 12 },\n\t};\n\tint[2][*] pair = {\n\t\t{ 1, 2 },\n\t\t{ 3, 4 }\n\t};\n"
		"\tint[] z = { 1, 2, };\n}\n", &expand);
}

fn void expand_writes_type_bodies_on_several_lines() @test
{
	Config expand = c3f::defaults();
	assert(@ok(expand.set("c3f_style", "stdlib")));
	assert(@ok(expand.set("c3f_one_line_blocks", "expand")));
	String src = "struct Vec { int a; int b; }\nunion U { int a; float b; }\nenum Shade : char { DARK, DIM, BRIGHT, }\nconstdef Mode : int { OFF, ON = 7 }\n"
		"bitstruct Flags : char { bool on : 0; int level : 1..3; }\nstruct Outer { struct inner { int x; } int y; }\n";
	String want = "struct Vec\n{\n\tint a;\n\tint b;\n}\nunion U\n{\n\tint a;\n\tfloat b;\n}\nenum Shade : char\n{\n\tDARK,\n\tDIM,\n\tBRIGHT,\n}\n"
		"constdef Mode : int\n{\n\tOFF,\n\tON = 7\n}\n"
		"bitstruct Flags : char\n{\n\tbool on : 0;\n\tint level : 1..3;\n}\n"
		"struct Outer\n{\n\tstruct inner\n\t{\n\t\tint x;\n\t}\n\tint y;\n}\n";
	check(src, want, &expand);
	// members on lines of their own already: one member per line, also where two shared a line
	check("enum Shade : char\n{\n\tDARK, DIM,\n\tBRIGHT\n}\n", "enum Shade : char\n{\n\tDARK,\n\tDIM,\n\tBRIGHT\n}\n", &expand);
	// the parameters of an enum are not members
	check("enum Op : int (String name) { ADD(\"add\"), SUB(\"sub\") }\n", "enum Op : int (String name)\n{\n\tADD(\"add\"),\n\tSUB(\"sub\")\n}\n", &expand);
	// a faultdef with several members gets one per line, a single one stays
	check("faultdef LOST, GONE;\nfaultdef LATE;\n", "faultdef\n\tLOST,\n\tGONE;\nfaultdef LATE;\n", &expand);
	// the default writes them as they are
	check(src, src);
}

fn void expand_puts_the_brace_of_an_empty_body_where_the_brace_style_says() @test
{
	Config expand = c3f::defaults();
	assert(@ok(expand.set("c3f_style", "stdlib")));
	assert(@ok(expand.set("c3f_one_line_blocks", "expand")));
	String src = "fn void noop() {}\nstruct Sink (Stream) {}\nfn void f(int x)\n{\n\tif (x) {} else {}\n\tcb = fn void() {};\n\tapply(fn void() {}, 1);\n}\n";
	check(src, "fn void noop()\n{}\nstruct Sink (Stream)\n{}\nfn void f(int x)\n{\n\tif (x)\n\t{}\n\telse\n\t{}\n\tcb = fn void() {};\n"
		"\tapply(fn void() {}, 1);\n}\n", &expand);
	check("fn void noop()\n{}\n", "fn void noop()\n{}\n", &expand);
	// K&R keeps (and joins) it on the line, and linux moves only the brace of a function
	Config knr = c3f::defaults();
	assert(@ok(knr.set("c3f_style", "knr")));
	assert(@ok(knr.set("c3f_one_line_blocks", "expand")));
	check("fn void noop()\n{}\nstruct Sink (Stream)\n{}\n", "fn void noop() {}\nstruct Sink (Stream) {}\n", &knr);
	Config linux = c3f::defaults();
	assert(@ok(linux.set("c3f_brace_style", "linux")));
	assert(@ok(linux.set("c3f_one_line_blocks", "expand")));
	check("fn void noop() {}\nstruct Sink {}\nfn void f(int x)\n{\n\tif (x) {}\n}\n", "fn void noop()\n{}\nstruct Sink {}\nfn void f(int x)\n{\n\tif (x) {}\n}\n", &linux);
	// the default leaves an empty body where it is
	check(src, src);
	// ... and a one-line block that starts its line keeps its else, as without expand
	check("fn void f()\n{\n\tif (x)\n\t{ a(); } else { b(); }\n}\n", "fn void f()\n{\n\tif (x)\n\t{ a(); } else { b(); }\n}\n");
}

fn void while_style_places_the_while_of_a_do_loop() @test
{
	String own = "fn void f()\n{\n\tdo\n\t{\n\t\tstep();\n\t}\n\twhile (more());\n}\n";
	String cud = "fn void f()\n{\n\tdo\n\t{\n\t\tstep();\n\t} while (more());\n}\n";
	check(own, own);
	check(cud, cud);
	Config c = c3f::defaults();
	assert(@ok(c.set("c3f_while_style", "own_line")));
	check(cud, own, &c);
	assert(@ok(c.set("c3f_while_style", "same_line")));
	check(own, cud, &c);
	// the while loop after a block is not a do loop
	check("fn void f()\n{\n\t{\n\t\tstep();\n\t}\n\twhile (more()) step();\n}\n", "fn void f()\n{\n\t{\n\t\tstep();\n\t}\n\twhile (more()) step();\n}\n", &c);
}

fn void man_page_documents_every_option() @test
{
	const String MAN = (String)$embed("../c3f.1.scd");
	foreach (k : Key::values)
	{
		String name = k.name;
		String line = "";
		foreach (l : MAN.tsplit("\n")) if (l.starts_with(string::tformat("*%s* =", name))) line = l;
		assert(line.len > 0, "option %s is not in c3f.1.scd", name);
		foreach (v : c3f::allowed_values(k).tsplit(", "))
		{
			if (v.len == 0 || v[0] < 'a' || v[0] > 'z' || @ok(v.index_of_char(' '))) continue;
			assert(@ok(line.index_of(v)), "value %s of %s is not in c3f.1.scd", v, name);
		}
		// the values are written default first (for the options that list their values by name)
		Config defaults = c3f::defaults();
		String def = defaults.value_text(k);
		String first = line.tsplit(" = ")[1].tsplit(" | ")[0];
		if (allowed_values_by_name(k) && first.len > 0 && first[0] >= 'a' && first[0] <= 'z')
		{
			assert(first == def, "option %s: the man page lists %s first, the default is %s", name, first, def);
		}
	}
}

<* The error text for one `--set key=value`. *>
fn String set_error(String key, String value)
{
	String error;
	String[1] sets = { string::tformat("%s=%s", key, value) };
	assert(@catch(c3f::load_config("x.c3", "", &sets, &error)) == c3f::BAD_CONFIG, "%s=%s was accepted", key, value);
	return error;
}

fn void removed_option_names_are_errors_that_list_the_valid_ones() @test
{
	String[] old = { "c3f_decl_spacing", "c3f_bracket_padding", "c3f_ct_indent", "c3f_wrap_budget" };
	String valid = c3f::option_names();
	foreach (name : old)
	{
		Config c = c3f::defaults();
		assert(@catch(c.set(name, "keep")) == c3f::UNKNOWN_KEY, "%s", name);
		String error = set_error(name, "keep");
		assert(error.contains(string::tformat("unknown option '%s'", name)), "%s", error);
		assert(error.contains(string::tformat("valid options: %s", valid)), "%s", error);
	}
	foreach (k : Key::values) assert(valid.contains(k.name));
}

fn void removed_option_values_are_errors_that_list_the_valid_ones() @test
{
	String[2][] old = {
		{ "c3f_continuation", "tab" },
		{ "c3f_align", "preserve" },
		{ "c3f_align_comments", "preserve" },
		{ "c3f_line_breaks", "preserve" },
		{ "c3f_line_breaks", "wrap_fit" },
		{ "c3f_line_breaks", "wrap-fit" },
		{ "c3f_top_level_decls", "one" },
		{ "c3f_else_style", "cuddle" },
		{ "c3f_while_style", "cuddle" },
		{ "c3f_else_style", "own-line" },
		{ "c3f_space_inside_brackets", "none" },
		{ "c3f_space_inside_braces", "space" },
	};
	foreach (kv : old)
	{
		Config c = c3f::defaults();
		assert(@catch(c.set(kv[0], kv[1])) == c3f::BAD_VALUE, "%s=%s", kv[0], kv[1]);
		String error = set_error(kv[0], kv[1]);
		assert(error.contains(string::tformat("invalid value '%s'", kv[1])), "%s", error);
		assert(error.contains(string::tformat("valid values: %s", c3f::allowed_values(c3f::key_from_name(kv[0])!!))), "%s", error);
	}
	assert(set_error("c3f_line_breaks", "wrap_fit").contains("keep, wrap, wrap_rewrite, reflow"));
}

fn void every_option_lists_its_valid_values_in_the_error() @test
{
	foreach (k : Key::values)
	{
		if (k == Key.STYLE) continue;
		assert(c3f::allowed_values(k).len > 0, "%s", k.name);
		assert(set_error(k.name, "no such value").contains(c3f::allowed_values(k)), "%s", k.name);
	}
}

fn void strict_function_type_parameters_are_tight() @test
{
	Config strict = c3f::defaults();
	// the '(' of a function type is tight after its optional, pointer or array result, as after a base type
	check("module m;\nalias P = fn int?(int x);\nalias Q = fn int*(int x);\nalias R = fn int[](int x);\nalias S = fn void(int x);\n",
	      "module m;\nalias P = fn int?(int x);\nalias Q = fn int*(int x);\nalias R = fn int[](int x);\nalias S = fn void(int x);\n", &strict);
	check("module m;\nalias P = fn Foo?(int x);\nvar cb = fn int?(int x) { return x; };\n",
	      "module m;\nalias P = fn Foo?(int x);\nvar cb = fn int?(int x) { return x; };\n", &strict);
	// a named function keeps its '(' after the name, with or without an optional result
	check("module m;\nfn int? f(int x) { return x; }\n", "module m;\nfn int? f(int x) { return x; }\n", &strict);
	// a ternary's '(' is not a parameter list
	check("fn void f()\n{\n\tx = a?(b);\n}\n", "fn void f()\n{\n\tx = a ? (b);\n}\n", &strict);
}

fn void a_statement_semicolon_joins_the_code_before_it() @test
{
	Config strict = c3f::defaults();
	check("fn void f()\n{\n\tx = a\n\t;\n}\n", "fn void f()\n{\n\tx = a;\n}\n", &strict);
	// a ';' of a `for` header, or one after a comment, stays where it is
	check("fn void f()\n{\n\tfor (i = 0;\n\t\ti < n; i++) g();\n}\n", "fn void f()\n{\n\tfor (i = 0;\n\t\ti < n; i++) g();\n}\n", &strict);
	check("fn void f()\n{\n\tfoo(); // c\n\t;\n}\n", "fn void f()\n{\n\tfoo(); // c\n\t;\n}\n", &strict);
	// an empty body: `while (y)` and its ';' on the same line
	check("fn void f()\n{\n\twhile (y)\n\t;\n}\n", "fn void f()\n{\n\twhile (y);\n}\n", &strict);
}

fn void a_brace_that_breaks_after_its_opener_closes_on_its_own_line() @test
{
	Config strict = c3f::defaults();
	// the opener is followed by a line break, so its closer is too
	check("fn void f()\n{\n\tint[] v = {\n\t\t1, 2 };\n}\n", "fn void f()\n{\n\tint[] v = {\n\t\t1, 2\n\t};\n}\n", &strict);
	// an opener that is not followed by a break keeps its closer where it is
	check("fn void f()\n{\n\tint[] w = { 1, 2\n\t};\n}\n", "fn void f()\n{\n\tint[] w = { 1, 2\n\t};\n}\n", &strict);
	// a block keeps its brace style: nothing changes in the three styles
	Config knr = c3f::defaults();
	assert(@ok(knr.set("c3f_brace_style", "knr")));
	check("fn void f() {\n\tif (x) {\n\t\ta();\n\t}\n}\n", "fn void f() {\n\tif (x) {\n\t\ta();\n\t}\n}\n", &knr);
}

fn void a_top_level_declaration_starts_a_line() @test
{
	Config strict = c3f::defaults();
	// after the '}' of a function, and after the ';' of an alias or import
	check("fn int x(){@test1();}macro@test1(){return;}\n", "fn int x() { @test1(); }\nmacro @test1() { return; }\n", &strict);
	check("alias A = B; fn void f() {}\n", "alias A = B;\nfn void f() {}\n", &strict);
	check("import a; import b;\n", "import a;\nimport b;\n", &strict);
	// a declaration inside a block is not at the top level
	check("fn void f() { a(); b(); }\n", "fn void f() { a(); b(); }\n", &strict);
}

fn void strict_generic_arguments_are_tight_and_initializers_padded() @test
{
	Config strict = c3f::defaults();
	// generic arguments are type syntax: tight in strict, whatever was written
	check("module m;\nalias Ca = Aa{ int };\nalias Cb = Aa { int, 2 };\nalias Cc = Aa{ Aa{ Bb{ Ba} } };\n",
	      "module m;\nalias Ca = Aa{int};\nalias Cb = Aa{int, 2};\nalias Cc = Aa{Aa{Bb{Ba}}};\n", &strict);
	// a module's parameters are preceded by a space
	check("module a<Da>;\n", "module a <Da>;\n", &strict);
	// value initializers are padded
	check("fn void f()\n{\n\tint[] v = {1, 2};\n}\n", "fn void f()\n{\n\tint[] v = { 1, 2 };\n}\n", &strict);
}

fn void nullable_vector_types_are_tight_before_the_question_mark() @test
{
	Config strict = c3f::defaults();
	// `[<*>]?` is a nullable vector type, as `[]?` is: no space before the '?', one after it
	check("fn void f()\n{\n\tint[<*>]?x;\n\tint[<4>]?y;\n\tint[]?z;\n}\n", "fn void f()\n{\n\tint[<*>]? x;\n\tint[<4>]? y;\n\tint[]? z;\n}\n", &strict);
}

fn void empty_braces_and_compile_time_joins_follow_the_stdlib() @test
{
	Config strict = c3f::defaults();
	// an empty initializer is `{}`, whatever the line breaks in the source
	check("fn void f()\n{\n\tAa[] $out = {\n\t};\n\tx = (Aa){\n\t};\n}\n", "fn void f()\n{\n\tAa[] $out = {};\n\tx = (Aa){};\n}\n", &strict);
	// `+++=` is a compile-time operator: spaced on both sides
	check("macro m()\n{\n\t$out+++=(Aa){};\n}\n", "macro m()\n{\n\t$out +++= (Aa){};\n}\n", &strict);
	// a statement after `$endif` starts its own line
	check("macro m()\n{\n\t$if A:\n\t\tfoo();\n\t$endif*p = 1;\n}\n", "macro m()\n{\n\t$if A:\n\t\tfoo();\n\t$endif\n\t*p = 1;\n}\n", &strict);
}

fn void a_declaration_name_stays_on_the_line_of_its_type() @test
{
	Config strict = c3f::defaults();
	check("fn void f()\n{\n\tAa{int}\n\tx;\n\tint\n\ty = 1;\n}\n", "fn void f()\n{\n\tAa{int} x;\n\tint y = 1;\n}\n", &strict);
	check("module x;\nAa{\nint}\nx;\n", "module x;\nAa{int} x;\n", &strict);
	check("fn void f()\n{\n\tFoo*\n\tz;\n}\n", "fn void f()\n{\n\tFoo* z;\n}\n", &strict);
	// a name that is not a declaration is not joined: an operator or a call comes before it
	check("fn void f()\n{\n\tx = a *\n\tb;\n}\n", "fn void f()\n{\n\tx = a *\n\tb;\n}\n", &strict);
}

fn void a_generic_stays_on_one_line_whatever_the_indentation_after_its_break() @test
{
	Config strict = c3f::defaults();
	// the break is joined whether the next line is indented or not, in a body or at the top level
	check("module m;\nfn void f()\n{\n\tAa{int,\n\t\tint} y;\n\tAa{\n\t\tint} x;\n}\n",
	      "module m;\nfn void f()\n{\n\tAa{int, int} y;\n\tAa{int} x;\n}\n", &strict);
	check("module x;\nAa{\n\tint} y;\n", "module x;\nAa{int} y;\n", &strict);
}

<* Are the values of the option words (not numbers, ranges or free text)? *>
fn bool allowed_values_by_name(Key k) @local
{
	String v = c3f::allowed_values(k);
	return v.len > 0 && v[0] >= 'a' && v[0] <= 'z' && !v.contains(" to ") && !v.contains("or ");
}

fn void the_old_blank_lines_option_is_the_blank_top_level_decls() @test
{
	// `c3f_blank_lines_between_decls=1` is the old name of `c3f_top_level_decls=blank`
	Config old = c3f::defaults();
	(void)old.set("c3f_blank_lines_between_decls", "1");
	check("fn void a() {}\nfn void b() {}\n", "fn void a() {}\n\nfn void b() {}\n", &old);
	Config blank = c3f::defaults();
	(void)blank.set("c3f_top_level_decls", "blank");
	check("fn void a() {}\nfn void b() {}\n", "fn void a() {}\n\nfn void b() {}\n", &blank);
}

fn void the_wrap_tuning_options_are_read_back() @test
{
	// these options are documented: each is set, and read back as set
	Config c = c3f::defaults();
	(void)c.set("c3f_soft_max_line_length", "60");
	(void)c.set("c3f_wrap_cost_soft", "0.5");
	(void)c.set("c3f_wrap_cost_hard", "200");
	(void)c.set("c3f_wrap_cost_break", "3");
	(void)c.set("c3f_wrap_max_tokens", "500");
	assert(c.value_text(Key.SOFT_MAX_LINE_LENGTH) == "60");
	assert(c.value_text(Key.WRAP_COST_SOFT) == "0.5");
	assert(c.value_text(Key.WRAP_COST_HARD) == "200");
	assert(c.value_text(Key.WRAP_COST_BREAK) == "3");
	assert(c.value_text(Key.WRAP_MAX_TOKENS) == "500");
}

fn void a_generic_wider_than_the_line_is_not_broken_by_wrapping() @test
{
	// no break point inside the arguments of a generic: wrapping leaves them whole, and so does a second run
	Config wrap = c3f::defaults();
	(void)wrap.set("max_line_length", "30");
	(void)wrap.set("c3f_line_breaks", "wrap_rewrite");
	check("fn void f()\n{\n\tHashMap{String, UrlQueryValueList, FooBarBaz, QuuxQuuxQuux, AnotherLongName} x;\n}\n",
	      "fn void f()\n{\n\tHashMap{String, UrlQueryValueList, FooBarBaz, QuuxQuuxQuux, AnotherLongName} x;\n}\n", &wrap);
}

<* Formats under `settings` (key, value, ...) with the option that expands one-line blocks. *>
fn String expanded(String src, String[] settings) @local
{
	Config cfg = config_with(settings);
	assert(@ok(cfg.set("c3f_one_line_blocks", "expand")));
	return settled_cfg(src, &cfg);
}

fn void expanded_compile_time_branch_stays_inside_its_function() @test
{
	String src = "module t;\nfn void f7() { $if true: a(); $else b(); $endif }\n";
	String keep = expanded(src, { "c3f_compile_time_indent", "keep" });
	assert(keep == "module t;\nfn void f7()\n{\n\t$if true:\n\ta();\n\t$else\n\tb();\n\t$endif\n}\n", "got:\n%s", keep);
	String indent = expanded(src, { "c3f_compile_time_indent", "indent" });
	assert(indent == "module t;\nfn void f7()\n{\n\t$if true:\n\t\ta();\n\t$else\n\t\tb();\n\t$endif\n}\n", "got:\n%s", indent);
	String flush = expanded(src, { "c3f_compile_time_indent", "flush" });
	assert(flush == keep, "got:\n%s", flush);
	// a directive written at column 0 in the source stays there under keep
	String col0 = expanded("module t;\nfn void g()\n{\n$if true:\n\ta();\n$endif\n}\n", { "c3f_compile_time_indent", "keep" });
	assert(col0 == "module t;\nfn void g()\n{\n$if true:\n\ta();\n$endif\n}\n", "got:\n%s", col0);
}

fn void expanded_loop_before_a_while_loop_is_not_a_do_loop() @test
{
	String got = expanded("module t;\nfn void f(bool x)\n{\n\tfor (;;) { break; } while (x) { a(); }\n}\n", {});
	assert(got == "module t;\nfn void f(bool x)\n{\n\tfor (;;)\n\t{\n\t\tbreak;\n\t}\n\twhile (x)\n\t{\n\t\ta();\n\t}\n}\n", "got:\n%s", got);
	// the tail of a real do loop stays after its block
	got = expanded("module t;\nfn void f(bool x)\n{\n\tdo { a(); } while (x);\n}\n", {});
	assert(got == "module t;\nfn void f(bool x)\n{\n\tdo\n\t{\n\t\ta();\n\t} while (x);\n}\n", "got:\n%s", got);
}

fn void a_star_before_a_dereference_is_a_spaced_operator() @test
{
	String src = "module t;\nfn void f(int a, int b, int* p)\n{\n\tint c = a ** b;\n\tint d = a * *p;\n\tint e = a**b;\n\tint g = **p;\n}\n";
	foreach (style : (String[]){ "stdlib", "strict", "knr" })
	{
		String got = settled(src, { "c3f_style", style });
		assert(got.contains("\tint c = a * *b;\n"), "got:\n%s", got);
		assert(got.contains("\tint d = a * *p;\n"), "got:\n%s", got);
		assert(got.contains("\tint e = a**b;\n"), "got:\n%s", got);
		assert(got.contains("\tint g = **p;\n"), "got:\n%s", got);
	}
}

fn void compile_time_operators_are_spaced_in_every_style() @test
{
	String src = "module t;\nmacro bool m($a, $b, $c)\n{\n\treturn $a&&&$b|||$c;\n}\nmacro m2($a, $b)\n{\n\treturn $a+++$b;\n}\n";
	foreach (style : (String[]){ "stdlib", "strict", "knr" })
	{
		String got = settled(src, { "c3f_style", style });
		assert(got.contains("\treturn $a &&& $b ||| $c;\n"), "got:\n%s", got);
		assert(got.contains("\treturn $a +++ $b;\n"), "got:\n%s", got);
	}
}

<* Formats `src`, compares with `want`, and checks that formatting again changes nothing. *>
fn void keeps(String src, String want) @local
{
	Config c = c3f::defaults();
	String got = fmt_with(src, &c);
	if (got != want) io::eprintfn("--- want ---\n%s--- got ---\n%s---", want, got);
	assert(got == want);
	String again = fmt_with(got, &c);
	if (again != got) io::eprintfn("--- not idempotent ---\n%s---", again);
	assert(again == got);
}

fn String body(String line) @local => "fn void f()\n{\n".tconcat(line).tconcat("\n}\n");

// ---- trailing blanks at the end of a `//` comment ----

fn void line_comment_loses_trailing_blanks() @test
{
	keeps(body("\t// trailing   "), body("\t// trailing"));
	keeps(body("\tfoo(); // a \t \t"), body("\tfoo(); // a"));
	keeps(body("\t/// doc  "), body("\t/// doc"));
	// the text stays as it is, also the blanks inside it
	keeps(body("\t// a   b \t c  "), body("\t// a   b \t c"));
}

fn void blank_line_comment_becomes_empty() @test
{
	keeps(body("\t//   "), body("\t//"));
	keeps(body("\t//\t"), body("\t//"));
}

fn void blanks_stay_where_the_source_is_kept() @test
{
	// off regions are copied as written
	keeps(body("\t// c3f off\n\t// kept   \n\t// c3f on"), body("\t// c3f off\n\t// kept   \n\t// c3f on"));
	// the inner lines of a block comment are not touched
	String s = body("\t/* a   \n\t   b   */");
	keeps(s, s);
}

fn void line_comment_blanks_with_crlf() @test
{
	Config c = c3f::defaults();
	String got = fmt_with("fn void f()\r\n{\r\n\t// a  \r\n\tx(); //   \r\n}\r\n", &c);
	assert(got == "fn void f()\r\n{\r\n\t// a\r\n\tx(); //\r\n}\r\n");
	// at the end of the file, without a line break
	assert(fmt_with("int x; // a  ", &c) == "int x; // a\n");
}

<* The width of a line's indentation, tabs counted as `tw` columns. *>
fn sz indent_width(String line, sz tw) @local
{
	sz w;
	foreach (c : line)
	{
		if (c == '\t')
		{
			w = (w / tw + 1) * tw;
		}
		else if (c == ' ')
		{
			w++;
		}
		else
		{
			break;
		}
	}
	return w;
}

fn sz line_with(String[] lines, String marker) @local
{
	foreach (i, l : lines) if (l.trim().starts_with(marker)) return i;
	unreachable("no line with %s", marker);
}

<*
 A header that goes over two lines and ends in '{' (K&R and linux braces): the body is one level
 in from the line the header starts on, and the '}' is in its column, whatever the continuation
 line's own indent is.
*>
fn void check_header(String first, String cont, String body, String open_line, String[] settings, sz tw, sz unit) @local
{
	String src = string::tformat("fn void g()\n{\n\t%s\n\t\t\t%s\n\t\t%s\n\t}\n}\n", first, cont, body);
	Config cfg = c3f::defaults();
	for (sz i = 0; i + 1 < settings.len; i += 2) assert(@ok(cfg.set(settings[i], settings[i + 1])));
	String once = fmt_with(src, &cfg);
	assert(fmt_with(once, &cfg) == once, "not idempotent:\n%s", once);
	String[] lines = once.tsplit("\n");
	sz head = line_with(lines, open_line);
	sz b = line_with(lines, body);
	sz hw = indent_width(lines[head], tw);
	assert(indent_width(lines[b], tw) == hw + unit, "body of '%s' in:\n%s", first, once);
	assert(indent_width(lines[b + 1], tw) == hw, "closing brace of '%s' in:\n%s", first, once);
}

fn void braces_after_a_continued_header_follow_the_statement() @test
{
	String[][] styles = {
		{ "c3f_style", "knr" },
		{ "c3f_brace_style", "linux" },
	};
	String[] continuations = { "keep", "indent", "align" };
	foreach (st : styles)
	{
		foreach (cont : continuations)
		{
			// tabs, and spaces with a tab width that is not the indent width
			String[][] indents = {
				{ "indent_style", "tab" },
				{ "indent_style", "space", "tab_width", "8", "indent_size", "4" },
			};
			foreach (ind : indents)
			{
				List{String} l;
				l.tinit();
				l.push(st[0]);
				l.push(st[1]);
				l.push("c3f_continuation");
				l.push(cont);
				foreach (x : ind) l.push(x);
				String[] set = l.array_view();
				sz tw = ind.len > 2 ? 8 : 4;
				sz unit = 4;
				check_header("if (a &&", "b) {", "body();", "if (a", set, tw, unit);
				check_header("while (a &&", "b) {", "body();", "while (a", set, tw, unit);
				check_header("foreach (i,", "v : list) {", "body();", "foreach (i", set, tw, unit);
				check_header("for (int i = 0;", "i < 3; i++) {", "body();", "for (int", set, tw, unit);
				check_header("struct Foo @align(", "4) {", "int a;", "struct Foo", set, tw, unit);
			}
		}
	}
}

<* Formats `src`, compares with `want`, and checks that formatting again changes nothing. *>
fn void expect(String src, String want, Config* cfg) @local
{
	String got = fmt_with(src, cfg);
	assert(got == want, "want:\n%s\ngot:\n%s", want, got);
	assert(fmt_with(got, cfg) == got, "not idempotent:\n%s", got);
}

fn void top_level_function_headers_and_lambdas() @test
{
	Config knr = c3f::defaults();
	assert(@ok(knr.set("c3f_style", "knr")));
	expect("fn void f(int a,\n\t\tint b) {\n\tx();\n}\n", "fn void f(int a,\n\t\tint b) {\n\tx();\n}\n", &knr);
	expect("fn void f(int a,\n    int b) {\n    x();\n}\n", "fn void f(int a,\n    int b) {\n\tx();\n}\n", &knr);
	Config linux = c3f::defaults();
	assert(@ok(linux.set("c3f_brace_style", "linux")));
	expect("fn void f(int a,\n\t\tint b) {\n\tx();\n}\n", "fn void f(int a,\n\t\tint b)\n{\n\tx();\n}\n", &linux);
	// a lambda body in an argument list keeps its layout
	expect("fn void f()\n{\n\tfoo(a,\n\t\tfn void() {\n\t\t\tx();\n\t\t}, b);\n\tfoo(fn void(int q) {\n\t\ty();\n\t});\n}\n",
	      "fn void f() {\n\tfoo(a,\n\t\tfn void() {\n\t\t\tx();\n\t\t}, b);\n\tfoo(fn void(int q) {\n\t\ty();\n\t});\n}\n", &knr);
}

fn void the_generated_table_spaces_shifts_and_keeps_products_in_a_literal_tight() @test
{
	// the spacing table learned from the standard library: `a << 4` (363 of 364 cases); a product inside a
	// matrix literal is written tight, as the quaternion module writes it (a plain expression is spaced)
	Config stdlib = config_with({ "c3f_style", "stdlib" });
	check("fn void f()\n{\n\tm = {\n\t\t1 - 2*y*y - 2*z*z,   2*x*y + 2*z*w,\n\t};\n\tch = a << 4;\n}\n",
	      "fn void f()\n{\n\tm = {\n\t\t1 - 2*y*y - 2*z*z,   2*x*y + 2*z*w,\n\t};\n\tch = a << 4;\n}\n", &stdlib);
}

fn void wrapping_keeps_calls_and_ternaries_together() @test
{
	Config c = c3f::defaults();
	assert(@ok(c.set("max_line_length", "80")));
	assert(@ok(c.set("c3f_line_breaks", "wrap")));
	assert(@ok(c.set("tab_width", "8")));
	// before `&&` rather than between the arguments of a call
	check("fn void f()\n{\n\tif (configuration.enabled && validate_the_input(configuration.input, configuration.limit))\n\t{\n\t\tx();\n\t}\n}\n",
	      "fn void f()\n{\n\tif (configuration.enabled\n\t\t&& validate_the_input(configuration.input, configuration.limit))\n\t{\n\t\tx();\n\t}\n}\n", &c);
	check("fn void f()\n{\n\ttotal = compute_first_part_of_it(alpha, beta) + compute_second(gamma, delta, epsilon);\n}\n",
	      "fn void f()\n{\n\ttotal = compute_first_part_of_it(alpha, beta)\n\t\t+ compute_second(gamma, delta, epsilon);\n}\n", &c);
	// after `=` or ',' rather than inside a ternary that then fits
	check("fn void f()\n{\n\tString description_text = package.has_description ? package.description : \"(none)\";\n}\n",
	      "fn void f()\n{\n\tString description_text =\n\t\tpackage.has_description ? package.description : \"(none)\";\n}\n", &c);
	check("fn void f()\n{\n\tfoo(aaaaaaaaaaaaaaaaaaaaaa, bbbbbbbbbbbbbbbbbbbbbbbbbbb, c ? ddddddddd : eeeeeeeeeeee);\n}\n",
	      "fn void f()\n{\n\tfoo(aaaaaaaaaaaaaaaaaaaaaa, bbbbbbbbbbbbbbbbbbbbbbbbbbb,\n\t\tc ? ddddddddd : eeeeeeeeeeee);\n}\n", &c);
	// a ternary that has to break does so at '?' or ':', not inside its condition
	check("fn void f()\n{\n\tx = first_condition_flag && second_condition_flag ? long_call_one(aaaa) : other(bb);\n}\n",
	      "fn void f()\n{\n\tx = first_condition_flag && second_condition_flag ? long_call_one(aaaa)\n\t\t: other(bb);\n}\n", &c);
}
