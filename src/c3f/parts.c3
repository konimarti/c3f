module c3f;
import c3::lexer, std::collections::list, std::io;

// The later passes of wrapping format only what the pass before has changed.
//
// A file is cut between top-level declarations that a blank line separates. Indentation, line
// breaks, spacing, wrapping and alignment do not reach across such a cut, so each part can be
// formatted on its own. Formatting is a function of its input: a part that a pass left byte for
// byte as it found it comes out of the next pass the same, so only the others are formatted again.

<* A place to cut: before token `tok`, which is at `start` of the output; the part before it ends at `end`. *>
struct Cut
{
	sz tok;
	sz end;
	sz start;
}

struct Part
{
	String gap;     // the blank lines before it, as in the output
	String text;
	bool   dirty;   // the last pass changed it
	bool   wraps;   // the last pass that formatted it wrapped something in it
}

<* Where the output can be cut, as token numbers (the offsets are filled in by emit). *>
fn void Fmt.find_cuts(&self, List{Cut}* cuts)
{
	Src* s = self.src;
	cuts.clear();
	sz ct_depth;
	for (sz i = 0; i < s.len(); i++)
	{
		Tok* t = &s.toks[i];
		if (i > 0 && ct_depth == 0 && self.cuts_before(i)) cuts.push({ .tok = i });
		if (is_ct_open(t.type)) ct_depth++;
		if (is_ct_end(t.type)) ct_depth--;
	}
}

<* A blank line at the top level (outside `$if`), after the end of a declaration and before the start of one. *>
fn bool Fmt.cuts_before(&self, sz i)
{
	Src* s = self.src;
	Tok* t = &s.toks[i];
	if (t.encl != NO || t.keep || t.cut || s.toks[i - 1].keep || t.src_nl < 2 || self.out[i].nl < 2) return false;
	sz p = s.prev_code(i);
	if (p == NO) return false;
	if (!(s.toks[p].type == EOS && s.toks[p].encl == NO) && !s.closes_top_level_body(p)) return false;
	// (between them only a comment at the end of the line: a comment above a declaration goes with it)
	for (sz k = p + 1; k < i; k++) if (s.toks[k].src_nl > 0) return false;
	sz j = t.code ? i : s.next_code(i);
	return j != NO && is_break_token(&s.toks[j], true);
}

<* The parts of `output`, which this was written from, cut at `cuts`. *>
fn void Fmt.split_parts(&self, String output, List{Cut}* cuts, List{Part}* parts)
{
	Src* s = self.src;
	for (sz n = 0; n <= cuts.len(); n++)
	{
		bool first = n == 0;
		bool last = n == cuts.len();
		sz a = first ? 0 : (*cuts)[n - 1].tok;
		sz b = last ? s.len() : (*cuts)[n].tok;
		sz from = first ? 0 : (*cuts)[n - 1].start;
		sz to = last ? output.len : (*cuts)[n].end;
		sz src_from = first ? 0 : s.toks[a].start;
		sz src_to = last ? s.text.len : s.end(b - 1);
		Part part = { .text = output[from:to - from] };
		if (!first) part.gap = output[(*cuts)[n - 1].end:from - (*cuts)[n - 1].end];
		// (a byte order mark is not in s.text: such a first part counts as changed)
		part.dirty = (first && s.bom) || part.text != s.text[src_from:src_to - src_from];
		parts.push(part);
	}
	foreach (k : self.wrapped_at) (*parts)[part_of(cuts, k)].wraps = true;
}

<* The number of the part that holds token k: how many cuts are at or before it. *>
fn sz part_of(List{Cut}* cuts, sz k) @local
{
	sz low;
	sz high = cuts.len();
	while (low < high)
	{
		sz mid = (low + high) / 2;
		if ((*cuts)[mid].tok <= k)
		{
			low = mid + 1;
		}
		else
		{
			high = mid;
		}
	}
	return low;
}

fn String join_parts(List{Part}* parts)
{
	DString d;
	d.tinit();
	foreach (p : *parts)
	{
		d.append(p.gap);
		d.append(p.text);
	}
	return d.str_view();
}
