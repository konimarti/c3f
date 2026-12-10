module c3f;
import c3::lexer, std::collections::list, std::sort;

struct Note
{
	sz     line;
	String text;
}

struct FormatResult
{
	String         text;
	bool           changed;
	bool           fallback;   // a place could not be formatted safely and was kept as written
	sz             verified;   // how many results were lexed again and compared (`verify`)
	List{Note}     notes;
}

fn void FormatResult.free(&self)
{
	alloc::free(self.notes.allocator, self.text.ptr);
	foreach (n : self.notes) free_note(n, self.notes.allocator);
	self.notes.free();
}

fn void free_note(Note n, Allocator a) @local => alloc::free(a, n.text.ptr);

const int MAX_ATTEMPTS = 8;
const int WRAP_PASSES = 3;

faultdef UNVERIFIED;

<*
 Format C3 source.
 @param a : "allocator for the result"
 @param verify : "lex the result again, compare it with the input token by token and keep what differs as written"
*>
fn FormatResult format(Allocator a, String input, Config* cfg, bool verify = false) => @pool()
{
	FormatResult r;
	r.notes.init(a);
	// c3c drops a '\r' that is not part of "\r\n" before it reads the file, so a comment goes on
	// past it; formatting would have to agree on where that comment ends: keep the file
	foreach (i, c : input)
	{
		if (c != '\r' || (i + 1 < input.len && input[i + 1] == '\n')) continue;
		r.fallback = true;
		r.notes.push({ input[:i].count("\n") + 1, "carriage return without a newline; the file was kept as written".copy(a) });
		r.text = input.copy(a);
		return r;
	}
	Config settled = *cfg;
	settled.finish();
	String text = format_pass(&r, a, input, &settled, verify);
	r.text = text.copy(a);
	r.changed = r.text != input;
	return r;
}

fn String format_pass(FormatResult* r, Allocator a, String input, Config* settled, bool verify) @local
{
	bool wraps = settled.line_breaks != KEEP && settled.max_line_length != 0;
	WrapMemo memo;
	if (wraps) memo.init();
	defer if (wraps) memo.free();
	List{Part} parts;
	parts.tinit();
	String first = format_text(input, settled, r, a, wraps ? &memo : null, verify, parts: wraps ? &parts : null)!!;   // (never fails: it keeps places)
	String text = first;
	// `wrap_rewrite`: a body that cannot move to the next line without braces gets them (and the statement is
	// joined again); the next pass lays it out
	if (settled.line_breaks == WRAP_REWRITE && !r.fallback) text = brace_long_bodies(first, settled);
	// wrapping can turn one statement into several (a '{' that now ends a line opens a block),
	// which the next run may wrap again: repeat until nothing changes, so a second run never does
	// (if the first pass wrapped nothing, the text is formatted as without wrapping: one run is enough)
	if (wraps && (memo.wrapped || text != first))
	{
		// the whole text as one part: when it cannot be cut, when braces were added, when places are
		// kept as written (a later pass does not keep them: it has to see the whole file), and when there
		// is little to skip (formatting many parts costs more than formatting them as one)
		bool whole = parts.len() == 0 || text != first || r.fallback || mostly_dirty(&parts);
		if (whole)
		{
			parts.clear();
			parts.push({ .text = text, .dirty = true });
		}
		bool braced = text != first;
		// (the line endings are those of the file, which a part need not show)
		sz eol = text.index_of_char('\n') ?? 0;
		bool crlf = eol > 0 && text[eol - 1] == '\r';
		if (later_passes(&parts, settled, &memo, r, verify, crlf))
		{
			text = join_parts(&parts);
		}
		else if (braced)
		{
			text = first;   // (braces that were not laid out: the pass failed)
		}
	}
	return text;
}

<* Did the pass change nearly all of the text (more than 7/8)? *>
fn bool mostly_dirty(List{Part}* parts) @local
{
	sz dirty;
	sz all;
	foreach (p : *parts)
	{
		all += p.text.len;
		if (p.dirty) dirty += p.text.len;
	}
	return dirty > all - all / 8;
}

<*
 Format the parts that changed again, until none does. False if the first of these passes
 changed nothing or could not be verified; a later one that cannot is not used either.
*>
fn bool later_passes(List{Part}* parts, Config* settled, WrapMemo* memo, FormatResult* r, bool verify, bool crlf) @local
{
	// the notes are about the input; a later pass that fails verification is not used
	FormatResult later;
	later.notes.tinit();
	// only the last part ends the file
	Config inner = *settled;
	inner.insert_final_newline = false;
	// (the lines a split string adds can move what was wrapped before: one more pass)
	int passes = settled.line_breaks == WRAP_REWRITE ? WRAP_PASSES + 1 : WRAP_PASSES;
	bool any_change;
	for (int pass = 1; pass < passes; pass++)
	{
		List{Part} next;
		next.tinit();
		bool changed;
		foreach (n, p : *parts)
		{
			Part q = p;
			q.dirty = false;
			if (p.dirty)
			{
				memo.wrapped = 0;
				Config* c = n + 1 == parts.len() ? settled : &inner;
				String? again = format_text(p.text, c, &later, tmem, memo, verify, attempts: 1, sort: false, crlf: (int)crlf);   // (sorted by the first pass)
				if (catch again)
				{
					changed = false;
					next.clear();
					break;
				}
				q.text = again;
				q.dirty = again != p.text;
				q.wraps = memo.wrapped > 0;
				changed |= q.dirty;
			}
			next.push(q);
		}
		if (!changed) break;
		any_change = true;
		bool wrapped;
		foreach (n, q : next)
		{
			(*parts)[n] = q;
			wrapped |= q.wraps;
		}
		if (!wrapped) break;   // (it may still have re-indented what was wrapped before)
	}
	r.verified += later.verified;
	return any_change;
}

<*
 Format once; with `verify`, a place whose result differs from the input is kept as written and the rest
 is tried again (UNVERIFIED: the one attempt allowed failed).
 @param parts : "unless null, receives the result cut into parts that can be formatted again on their own"
 @param crlf : "1 or 0 to say whether the file's lines end in CRLF; -1: as the text's first line does"
*>
fn String? format_text(String original, Config* cfg, FormatResult* r, Allocator a, WrapMemo* memo, bool verify, int attempts = MAX_ATTEMPTS, bool sort = true, List{Part}* parts = null, int crlf = -1) @local
{
	String input = original;
	if (sort && cfg.sort_imports != OFF)
	{
		String sorted = sort_imports(original, cfg.sort_imports, cfg.max_blank_lines);
		if (sorted != original && same_tokens(original, sorted, cfg.sort_imports == SPLIT)) input = sorted;
	}
	Src s;
	s.init(input);
	if (crlf >= 0) s.crlf = crlf == 1;
	if (s.len() == 0) return input.trim().len == 0 ? "" : input;
	sort::mergesort(&s.unbalanced, fn int(Damage x, Damage y) => x.tok < y.tok ? -1 : x.tok > y.tok ? 1 : 0);
	foreach (d : s.unbalanced)
	{
		r.fallback = true;
		Tok* t = &s.toks[d.tok];
		if (d.cause.len)
		{
			String upto = d.last == s.len() - 1 ? "to the end of the file" : string::tformat("up to line %d", d.line);
			r.notes.push({ t.line, string::format(a, "%s; kept as written %s", d.cause, upto) });
			continue;
		}
		String what = is_opener(t.type) ? "unclosed" : "unopened";
		String upto = d.last == s.len() - 1 ? "to the end of the file" : string::tformat("up to line %d", s.toks[d.last].line);
		r.notes.push({ t.line, string::format(a, "%s '%s'; kept as written %s", what, t.text, upto) });
	}
	Fmt f;
	f.init(&s, cfg);
	f.memo = memo;
	List{String} texts;
	texts.tinit();
	sz noted = r.notes.len();
	List{Cut} cuts;
	cuts.tinit();
	for (int attempt = 1; ; attempt++)
	{
		f.breaks();
		f.layout();
		f.wrap();
		f.align();
		f.split_strings();
		// (a damaged file is formatted as a whole)
		if (parts && s.unbalanced.len() == 0) f.find_cuts(&cuts);
		String output = f.emit(verify ? &texts : null, &cuts);
		sz bad = NO;
		if (verify)
		{
			r.verified++;
			bad = f.verify(output, &texts);
		}
		if (bad == NO)
		{
			if (parts && cuts.len()) f.split_parts(output, &cuts, parts);
			return output;
		}
		if (attempt == attempts)
		{
			if (attempts == 1) return UNVERIFIED~;   // a later pass: the input is a verified result already
			// the places noted so far are part of the file, which is kept as a whole
			while (r.notes.len() > noted) free_note(r.notes.pop()!!, a);
			r.fallback = true;
			r.notes.push({ s.toks[bad].line, "could not be formatted safely; the file was kept as written".copy(a) });
			return original;
		}
		r.fallback = true;
		r.notes.push({ s.toks[bad].line, "could not be formatted safely; kept as written".copy(a) });
		s.keep_range(bad > 0 ? bad - 1 : 0, bad + 1);
	}
}

<*
 Do a and b hold the same tokens, in any order? (A reordering must not lose or add any.)
 Splitting import lists changes the number of `import`, `,` and `;`, so those are left out then.
*>
fn bool same_tokens(String a, String b, bool split) @local
{
	List{String} ta = token_texts(a, split);
	List{String} tb = token_texts(b, split);
	if (ta.len() != tb.len()) return false;
	sort::mergesort(&ta, fn int(String x, String y) => x.compare_to(y));
	sort::mergesort(&tb, fn int(String x, String y) => x.compare_to(y));
	foreach (i, t : ta) if (t != tb[i]) return false;
	return true;
}

fn List{String} token_texts(String text, bool split) @local
{
	List{String} l;
	l.tinit();
	Recovering lx;
	lx.init(text);
	while (try t = lx.next())
	{
		if (t.type == EOF) break;
		if (split && (t.type == IMPORT || t.type == COMMA || t.type == EOS)) continue;
		l.push(t.text);
	}
	return l;
}
