module c3f_test;
import c3f, std::io;

// The later passes of wrapping format only the declarations the pass before changed.

// each needs wrapping in a way that gives a second pass something to do
const String[] DECLS = {
	// a header that wraps and ends in '{', whose block then has a line to wrap
	"fn void header(int first_parameter, int second_parameter, int third_parameter) {\n\tcall_something(first_parameter, second_parameter, third_parameter);\n}\n",
	// nested blocks
	"fn void nested()\n{\n\tif (a) { while (b) { for (int i = 0; i < count; i++) { total += compute_weight(i, values, scale_factor); } } }\n}\n",
	// a lambda in a long call
	"fn void lambda()\n{\n\tsort_by(&list_of_things, fn int(Thing x, Thing y) { return x.key_of_the_thing - y.key_of_the_thing; }, allocator);\n}\n",
	// compile-time bodies
	"macro ct($Type)\n{\n\t$if $Type::size > 8:\n\t\tcall_something_with_a_long_name(first_argument, second_argument, third_argument);\n\t$else\n\t\treturn { .first_member = first_value, .second_member = second_value };\n\t$endif\n}\n",
	// comments on wrapped lines
	"fn void comments()\n{\n\tcall_something_with_a_long_name(first_argument, second_argument); // trailing\n\tx = first_value + second_value + third_value + fourth_value + fifth; /* block */\n}\n",
	// a case body on its label's line, whose lines align under it once wrapped
	"fn void cases()\n{\n\tswitch (x)\n\t{\n\t\tcase FIRST_KIND: return call_something_with_a_long_name(first_argument, second_argument);\n\t\tcase OTHER: return 0;\n\t}\n}\n",
	// an initializer that opens a block once wrapped
	"fn Rect Rect.moved(self, Vec offset)\n{\n\treturn { .origin = self.origin + offset, .size = self.size };\n}\n",
};

fn void wrapped_declarations_settle() @test
{
	String[] modes = { "wrap", "reflow", "wrap_rewrite" };
	String[] widths = { "30", "40", "60" };
	foreach (decl : DECLS)
	{
		foreach (mode : modes)
		{
			foreach (width : widths) stable_with(decl, { "c3f_line_breaks", mode, "max_line_length", width });
		}
	}
}

<* Each declaration comes out the same on its own as between all the others. *>
fn void a_declaration_formats_the_same_among_others() @test
{
	String[] modes = { "wrap", "reflow" };
	String[] widths = { "30", "40", "60", "100" };
	foreach (mode : modes)
	{
		foreach (width : widths)
		{
			DString file;
			file.tinit();
			DString want;
			want.tinit();
			foreach (i, decl : DECLS)
			{
				// (an unchanged declaration and a comment of its own between them)
				if (i)
				{
					file.append("\n// next\n\n");
					want.append("\n// next\n\n");
				}
				file.append(decl);
				want.append(settled(decl, { "c3f_line_breaks", mode, "max_line_length", width }));
			}
			String got = settled(file.str_view(), { "c3f_line_breaks", mode, "max_line_length", width });
			assert(got == want.str_view(), "%s %s:\n%s", mode, width, got);
		}
	}
}

fn void later_passes_keep_the_line_endings() @test
{
	// the part that is formatted again has no line break that says CRLF before its own first one
	String src = "int x; // a\r\n\r\nfn Rect Rect.moved(self, Vec offset)\r\n{\r\n\treturn { .origin = self.origin + offset, .size = self.size };\r\n}\r\n";
	String got = settled(src, { "c3f_line_breaks", "wrap", "max_line_length", "40" });
	assert(got.count("\r\n") == got.count("\n"), "got:\n%s", got);
}
