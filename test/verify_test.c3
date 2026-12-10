module c3f_test;
import c3f, c3f::cli, std::io;

const String SRC = "fn void f()\n{\n\ta=1;\n\tb=2;\n\tpoison=3;\n\tc=4;\n\td=5;\n}\n";

fn void verify_keeps_a_place_that_fails() @test
{
	c3f::verify_fails_at = "poison";
	defer c3f::verify_fails_at = "";
	Config cfg = c3f::defaults();
	FormatResult r = c3f::format(tmem, SRC, &cfg, verify: true);
	assert(r.fallback);
	assert(r.notes.len() == 1 && r.notes[0].line == 5, "%d notes", r.notes.len());
	assert(r.notes[0].text == "could not be formatted safely; kept as written");
	// the place (the token and its neighbours) is as written, the rest is formatted
	assert(r.text.contains("\tpoison= 3;"), "got:\n%s", r.text);
	assert(r.text.contains("\ta = 1;") && r.text.contains("\td = 5;"), "got:\n%s", r.text);
	assert(r.verified == 2);   // the failed result and the one without the place
}

fn void without_verify_nothing_is_lexed_again() @test
{
	// the same failure would be there, but nothing looks for it
	c3f::verify_fails_at = "poison";
	defer c3f::verify_fails_at = "";
	Config cfg = c3f::defaults();
	FormatResult r = c3f::format(tmem, SRC, &cfg);
	assert(r.verified == 0);
	assert(!r.fallback);
	assert(r.text.contains("\tpoison = 3;"), "got:\n%s", r.text);
	// nor in the later passes of wrapping
	assert(@ok(cfg.set("max_line_length", "40")));
	assert(@ok(cfg.set("c3f_line_breaks", "wrap_rewrite")));
	String long_line = "fn void f()\n{\n\tif (first_condition && second_condition) call_something(first, second);\n}\n";
	assert(c3f::format(tmem, long_line, &cfg).verified == 0);
	assert(c3f::format(tmem, long_line, &cfg, verify: true).verified > 1);
}

fn void verify_is_a_flag() @test
{
	cli::Options opt;
	assert(@ok(opt.parse({ "c3f", "--verify", "-w", "x.c3" })));
	assert(opt.verify);
	cli::Options plain;
	assert(@ok(plain.parse({ "c3f", "-w", "x.c3" })));
	assert(!plain.verify);
}
