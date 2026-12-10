module c3f;
import c3::lexer, std::collections::list, std::collections::map;

// Line wrapping: `c3f_line_breaks = wrap | reflow`.
//
// A statement (a head line and its continuation lines) is a sequence of elements: runs of
// tokens that never break inside, and bracket spans. Between two elements there may be a
// wrap point (after ',', after '=', before a binary operator) with a cost multiplier. A span
// is laid out one of three ways: inline (items fill the line, wrapping at its commas),
// hanging (a break after the opener), or stacked (one item per line).
//
// The cost of a layout is the sum of: a price per character past the soft margin, a higher one
// per character past the hard margin, and a price per line break. Because columns are integers,
// the optimal cost of each piece as a function of its start column is kept as a table over the
// columns 0..W (a piecewise-linear function sampled at every column). A column of a table is
// computed when it is first asked for: most are never reached.
//
// A wrapped line is indented one level deeper than the line its innermost open bracket is on
// (see depths()), so the tables also depend on the depth of the line a piece starts on.

enum ElemKind : char @local { RUN, SPAN }

struct Elem @local
{
	ElemKind kind;
	sz       first;         // first token
	sz       width;         // RUN: rendered width
	sz       seq;           // SPAN: its inner sequence
}

enum Point : char @local { NONE, COMMA, ASSIGN, OPERATOR, OPEN, CLOSE }

<* A sequence of elements with wrap points between them. *>
struct Seq @local
{
	List{sz}    elems;
	List{Point} points;     // points[j]: before elems[j] (points[0] unused)
	List{float} mults;
	sz          depth;      // bracket nesting (breaks cost more the deeper they are)
	bool        magic;      // a trailing comma: one item per line
	bool        listed;     // c3f_wrap_lists = one_per_line: a list with commas, inline or one item per line
	bool        frozen;     // inside a one-line block: never breaks
	sz          tail;       // width of the text that has to follow it on its last line
}

enum Layout : char @local { INLINE, HANG, STACK }

<* Optimal cost of laying out a piece from one start column, and where it ends. *>
struct Cell @local
{
	float  cost;
	uint   end;      // the column it ends at
	ushort depth;    // the depth of the line it ends on
	char   pick;     // sequence step: bit 0 = break before the next element, bits 1-2 = this span's layout; KNOWN
}

// set in Cell.pick once the cell is computed
const char KNOWN @local = 0x80;

<* A step of the solver (see step_key): its cells by start column, and what is the same for all of them. *>
struct Step @local
{
	Cell[]   cells;
	sz       seq, open, j, cur;
	Layout   l;
	Elem     el;
	int      first_layout, last_layout, no_layout;   // the layouts of a span that are tried
	bool     more;          // an element follows
	bool     can_stay, can_break;
	sz       gap;           // the width between this element and the next
	sz       tail;          // a span's tail
	bool     broken_known;  // what follows after a break, the same for every column
	float    broken;
	sz       broken_end, broken_depth;
	Step*[3] lay;           // a span's steps under each layout, once needed
	Step*[4] stay;          // the step after j on the line, for the depths seen so far
	sz[4]    stay_depth;
	sz       stays;
}

struct Wrap @local
{
	Fmt*        f;
	List{Elem}  elems;
	List{Seq}   seqs;
	List{sz}     join_w; // its display width
	List{bool}   stmts;  // per token: a '{' with statements inside
	sz          first, last;
	Indent      base;
	sz          w;       // columns kept in a table
	float       c0, c1, cb;
	sz          m0, m1;
	sz          top;     // the statement's own sequence
	// the solver's steps, made on demand (see step_key)
	HashMap{ulong, Step*} steps;
	sz          cells;   // table cells made so far
	bool        overflow;   // more than MAX_CELLS: the statement is filled instead
	bool        eager;   // it could overflow: every column of a step is computed when the step is made
	Step*       none;    // what step() gives after an overflow
}

fn sz rank(TokenType t) @local
{
	switch (t)
	{
		case QUESTION: case COLON: case ELVIS: return 2;
		case OR: case CT_OR_OP: return 3;
		case AND: case CT_AND_OP: return 4;
		case EQEQ: case NOT_EQUAL: case LESS: case GREATER: case LESS_EQ: case GREATER_EQ: return 5;
		case PLUS: case MINUS: return 6;
		case QUESTQUEST: return 7;
		case AMP: case BIT_OR: case BIT_XOR: return 8;
		case SHL_OP: case SHR_OP: return 9;
		default: return 10;
	}
}

fn bool is_assign(TokenType t) @local
{
	switch (t)
	{
		case EQ: case PLUS_ASSIGN: case MINUS_ASSIGN: case MULT_ASSIGN: case DIV_ASSIGN: case MOD_ASSIGN:
		case SHL_ASSIGN: case SHR_ASSIGN: case BIT_AND_ASSIGN: case BIT_OR_ASSIGN: case BIT_XOR_ASSIGN:
		case CT_CONCAT_ASSIGN:
			return true;
		default:
			return false;
	}
}

// ---- building ------------------------------------------------------------------------------

<* Elements of tokens a..b (inclusive) as a new sequence; returns its index. *>
fn sz Wrap.build(&self, sz a, sz b, sz depth)
{
	Src* s = self.f.src;
	sz index = self.seqs.len();
	self.seqs.push({ .depth = depth });
	self.seqs[index].elems.tinit();
	self.seqs[index].points.tinit();
	self.seqs[index].mults.tinit();
	sz k = a;
	while (k <= b)
	{
		Tok* t = &s.toks[k];
		if (self.opens_span(k, b))
		{
			sz inner = self.build_span(k, depth + 1);
			self.elems.push({ .kind = SPAN, .first = k, .seq = inner });
			k = t.match + 1;
		}
		else
		{
			// a run up to the next wrap point or bracket
			sz r = k;
			sz width = text_width(t.text, 0, self.f.cfg.tab_width);
			while (r + 1 <= b && self.point_before(r + 1) == NONE && !self.opens_span(r + 1, b))
			{
				r++;
				width += self.join_w[r - self.first] + text_width(s.toks[r].text, 0, self.f.cfg.tab_width);
			}
			self.elems.push({ .kind = RUN, .first = k, .width = width });
			k = r + 1;
		}
		sz e = self.elems.len() - 1;   // the element just added (a span's inside was added before it)
		Point p = self.seqs[index].elems.len() ? self.point_before(self.elems[e].first) : Point.NONE;
		self.seqs[index].elems.push(e);
		self.seqs[index].points.push(p);
		self.seqs[index].mults.push(self.mult(p, self.elems[e].first, depth));
	}
	return index;
}

<*
 What follows a span on its line until the sequence around it can break: a span chooses its
 breaks for itself, so it has to see that text (`f(a, b)) return x;` breaks inside the
 arguments when the `return` does not fit).
*>
fn void Wrap.set_tails(&self, sz seq, sz tail)
{
	self.seqs[seq].tail = tail;
	sz n = self.seqs[seq].elems.len();
	for (sz j = 0; j < n; j++)
	{
		Elem* el = &self.elems[self.seqs[seq].elems[j]];
		if (el.kind != SPAN) continue;
		sz after;
		bool to_end = true;
		for (sz k = j + 1; k < n; k++)
		{
			Seq* q = &self.seqs[seq];
			Point p = q.points[k];
			if (!q.frozen && p != NONE && (p != CLOSE || q.stacks()))
			{
				to_end = false;
				break;
			}
			Elem* next = &self.elems[q.elems[k]];
			after += self.join_w[next.first - self.first];
			if (next.kind == RUN)
			{
				after += next.width;
				continue;
			}
			// a span right after (`f(a)[i]`): its opener is certain, the rest may break
			after += text_width(self.f.src.toks[next.first].text, 0, self.f.cfg.tab_width);
			if (!self.seqs[next.seq].frozen)
			{
				to_end = false;
				break;
			}
			after += self.span_width(next.first) - text_width(self.f.src.toks[next.first].text, 0, self.f.cfg.tab_width);
		}
		self.set_tails(el.seq, to_end ? after + tail : after);
	}
}

<* Width of the span opened at token `open` written on one line. *>
fn sz Wrap.span_width(&self, sz open)
{
	Src* s = self.f.src;
	sz w = text_width(s.toks[open].text, 0, self.f.cfg.tab_width);
	for (sz k = open + 1; k <= s.toks[open].match; k++) w += self.join_w[k - self.first] + text_width(s.toks[k].text, 0, self.f.cfg.tab_width);
	return w;
}

fn bool Wrap.opens_span(&self, sz k, sz b)
{
	Tok* t = &self.f.src.toks[k];
	return (t.type == LPAREN || t.type == LBRACKET || (t.type == LBRACE && t.brace == INIT))
		&& t.match != NO && t.match <= b && !self.has_statements(k);
}

<* Is token k inside a one-line block `{ a; b; }`? Breaking there would make it a block of several lines. *>
fn bool Wrap.blocked(&self, sz k)
{
	Src* s = self.f.src;
	for (sz e = s.toks[k].encl; e != NO && e >= self.first; e = s.toks[e].encl)
	{
		Tok* o = &s.toks[e];
		if (self.has_statements(e)) return true;
		// generic arguments, block bodies, index brackets and attribute arguments stay on one line
		if (o.type == LBRACE && o.brace != INIT) return true;
		if (o.type == LBRACKET || o.type == LVEC) return true;
		if (o.type == LPAREN && e > 0 && is_attribute(s, e - 1)) return true;
		if (o.type == LPAREN && o.match != NO && s.is_cast_close(o.match)) return true;   // `(Type)x`
	}
	return false;
}

<* Is token k the name of an attribute (`@cname("x")` after a declaration), not a macro call (`return @m(x)`)? *>
fn bool is_attribute(Src* s, sz k) @local
{
	if (s.toks[k].type != AT_IDENT && s.toks[k].type != AT_TYPE_IDENT) return false;
	switch (s.type_at(s.prev_code(k)))
	{
		case IDENT: case TYPE_IDENT: case CONST_IDENT: case RPAREN: case RBRACKET: case AT_IDENT: case AT_TYPE_IDENT:
			return true;
		default:
			return false;
	}
}

<* A break after this comma starts a new element of the list the statement is in (enum values, table rows). *>
fn bool Wrap.list_comma(&self, sz k)
{
	Src* s = self.f.src;
	sz e = s.toks[k].encl;
	if (s.toks[k - 1].type != COMMA || e == NO || e >= self.first) return false;
	return s.toks[e].type == LBRACE && s.toks[e].brace != BLOCK;
}

<* A `{ … }` with statements inside (a one-line block) never breaks. *>
fn bool Wrap.has_statements(&self, sz open) @inline => open >= self.first && self.stmts[open - self.first];

<* Mark every `{` of the statement that has a ';' inside (once, instead of scanning per question). *>
fn void Wrap.find_statements(&self)
{
	Src* s = self.f.src;
	self.stmts.tinit();
	for (sz k = self.first; k <= self.last; k++) self.stmts.push(false);
	for (sz k = self.first; k <= self.last; k++)
	{
		if (s.toks[k].type != EOS) continue;
		for (sz e = s.toks[k].encl; e != NO && e >= self.first; e = s.toks[e].encl)
		{
			if (s.toks[e].type != LBRACE) continue;
			if (self.stmts[e - self.first]) break;
			self.stmts[e - self.first] = true;
		}
	}
}

<* The inside of a span, with its opener and closer as runs of their own. *>
fn sz Wrap.build_span(&self, sz open, sz depth)
{
	Src* s = self.f.src;
	sz close = s.toks[open].match;
	sz index = self.seqs.len();
	self.seqs.push({ .depth = depth, .magic = self.f.cfg.magic_comma && s.toks[close - 1].type == COMMA && close > open + 1,
		.frozen = self.blocked(open + 1) });
	Seq* q = &self.seqs[index];
	q.elems.tinit();
	q.points.tinit();
	q.mults.tinit();
	self.push_run(index, open, NONE, depth);
	if (close > open + 1)
	{
		sz inner = self.build(open + 1, close - 1, depth);
		Seq* in = &self.seqs[inner];
		foreach (j, e : in.elems)
		{
			Point p = j == 0 ? Point.OPEN : in.points[j];
			self.seqs[index].elems.push(e);
			self.seqs[index].points.push(p);
			self.seqs[index].mults.push(j == 0 ? self.mult(OPEN, open + 1, depth) : in.mults[j]);
		}
	}
	self.push_run(index, close, close > open + 1 ? Point.CLOSE : Point.NONE, depth);
	self.seqs[index].listed = self.f.cfg.wrap_lists == ONE_PER_LINE && self.is_list(index, open);
	return index;
}

<*
 Is the span a list whose elements go one per line when it wraps: arguments, parameters, initializer
 elements (it has a comma of its own; a parenthesized expression, a single argument and the
 header of a control statement or loop have none or are not lists)?
*>
fn bool Wrap.is_list(&self, sz seq, sz open)
{
	Src* s = self.f.src;
	if (self.seqs[seq].frozen || (open > 0 && is_control(s.toks[open - 1].type))) return false;
	Seq* q = &self.seqs[seq];
	foreach (j, p : q.points) if (j > 0 && p == COMMA) return true;
	return false;
}

fn bool Seq.stacks(&self) @inline => self.magic || self.listed;

fn void Wrap.push_run(&self, sz seq, sz tok, Point p, sz depth)
{
	sz e = self.elems.len();
	self.elems.push({ .kind = RUN, .first = tok, .width = text_width(self.f.src.toks[tok].text, 0, self.f.cfg.tab_width) });
	self.seqs[seq].elems.push(e);
	self.seqs[seq].points.push(p);
	self.seqs[seq].mults.push(self.mult(p, tok, depth));
}

<* Can the line break before token k? *>
fn Point Wrap.point_before(&self, sz k)
{
	Src* s = self.f.src;
	if (k <= self.first || k > self.last) return NONE;
	if (self.blocked(k)) return NONE;
	TokenType prev = s.toks[k - 1].type;
	if (prev == COMMA) return COMMA;
	// `=` inside parentheses (`for (int i = 0; …)`, named arguments) is no place to break
	if (is_assign(prev))
	{
		sz e = s.toks[k].encl;
		return e != NO && s.toks[e].type == LPAREN ? Point.NONE : Point.ASSIGN;
	}
	if (s.is_binary(k) && !is_assign(s.toks[k].type)) return OPERATOR;
	// the '?' and the ':' of a ternary (marked in pairs; the '?' of a type and the ':' of a label are not)
	if ((s.toks[k].type == QUESTION || s.toks[k].type == COLON) && s.toks[k].ternary) return OPERATOR;
	// strings written one after another (split by `wrap_rewrite`) stay where they are
	if (prev == STRING && s.toks[k].type == STRING && self.f.cfg.line_breaks == WRAP_REWRITE) return OPERATOR;
	return NONE;
}

// Break cost multipliers (times c3f_wrap_cost_break): per level of nesting, after an opener or
// before a closer, after '=', before an operator (plus per precedence rank: `||` is cheaper than `*`).
const float DEPTH_COST = 1.25f;
const float BRACKET_COST = 2.5f;
const float ASSIGN_COST = 1.05f;
// above ',' and '=', below `||`: a ternary stays whole where another break will do
const float TERNARY_COST = 1.1f;
const float OPERATOR_COST = 0.5f;
const float PRECEDENCE_COST = 0.25f;
// columns past the line limit that the cost tables cover before extrapolating
const sz SLACK_COLUMNS = 40;

<* Cost multiplier of a break: outer breaks and low-precedence operators are cheaper. *>
fn float Wrap.mult(&self, Point p, sz k, sz depth)
{
	float d = 1 + DEPTH_COST * (float)depth;
	switch (p)
	{
		case NONE: return 0;
		case COMMA: return d;
		case OPEN: case CLOSE: return BRACKET_COST * d;
		case ASSIGN: return ASSIGN_COST * d;
		case OPERATOR:
			sz r = rank(self.f.src.toks[k].type);
			return (r == 2 ? TERNARY_COST : OPERATOR_COST + PRECEDENCE_COST * (float)r) * d;
	}
}

// ---- solving -------------------------------------------------------------------------------

<*
 The depth of the line after a break before element j of seq, whose opener is on a line of
 depth `open`: as depths() writes it. Outside brackets one level deeper than the statement
 (a new element of an enclosing list: at its level); a closer at the opener's line; in a
 `{ … }` list the rest of an item two levels deeper; anything else one level deeper.
*>
fn sz Wrap.break_depth(&self, sz seq, sz j, sz open) => min(self.break_depth_of(seq, j, open), MAX_DEPTH);

fn sz Wrap.break_depth_of(&self, sz seq, sz j, sz open)
{
	Seq* q = &self.seqs[seq];
	if (seq == self.top) return self.list_comma(self.elems[q.elems[j]].first) ? 0 : 1;
	switch (q.points[j])
	{
		case CLOSE: return open;
		case OPEN: case COMMA: return open + 1;
		default: return self.f.src.toks[self.elems[q.elems[0]].first].type == LBRACE ? open + 2 : open + 1;
	}
}

fn sz Wrap.column_at(&self, sz depth) @inline => self.f.indent_width(self.base.deeper(depth));

fn float Wrap.text_cost(&self, sz c, sz width)
{
	sz end = c + width;
	float cost;
	if (end > self.m0) cost += self.c0 * (float)(end - max(c, self.m0));
	if (end > self.m1) cost += self.c1 * (float)(end - max(c, self.m1));
	return cost;
}

<* Value of a step at any column (past W the line only gets longer). *>
fn float Wrap.at(&self, Step* t, sz c, sz* end, sz* depth)
{
	sz k = min(c, self.w);
	Cell* cell = self.cell(t, k);
	*end = (sz)cell.end + (c - k);
	*depth = (sz)cell.depth;
	return cell.cost + (self.c0 + self.c1) * (float)(c - k);
}

<* Column k (0..W) of a step, computed if it is not yet. *>
fn Cell* Wrap.cell(&self, Step* t, sz k) @inline
{
	Cell* cell = &t.cells[k];
	if (!(cell.pick & KNOWN)) self.fill(t, k);
	return cell;
}

fn Cell[] Wrap.new_cells(&self)
{
	self.cells += self.w + 1;
	if (self.cells > MAX_CELLS) self.overflow = true;
	// c3vet:ignore[temp-escapes-struct]
	Cell[] cells = mem::talloc_array(Cell, self.w + 1);
	foreach (&x : cells) x.pick = 0;
	return cells;
}

<* Is the point before element j of seq allowed / forced under a layout? *>
fn bool Wrap.allowed(&self, Seq* q, sz j, Layout l)
{
	if (q.frozen) return false;
	switch (q.points[j])
	{
		case NONE: return false;
		case OPEN: return l != INLINE;
		case CLOSE: return q.stacks() && l == STACK;
		default: return !q.listed || l == STACK;
	}
}

fn bool Wrap.forced(&self, Seq* q, sz j, Layout l)
{
	if (q.frozen) return false;
	switch (q.points[j])
	{
		case OPEN: return l != INLINE;
		case COMMA: return l == STACK;
		case CLOSE: return q.stacks() && l == STACK;
		default: return false;
	}
}

<* A step is identified by its sequence, layout, the depth of the opener's line, element and the depth of the line the element starts on. *>
fn ulong step_key(sz seq, Layout l, sz open, sz j, sz cur) @local
{
	return (ulong)seq << 44 | (ulong)l.ordinal << 42 | (ulong)open << 32 | (ulong)j << 10 | (ulong)cur;
}

// line depths the tables tell apart (deeper lines are not wrapped sensibly anyway)
const sz MAX_DEPTH = 1023;

<*
 The best way to lay out elements j.. of seq (layout l, its opener on a line of depth `open`)
 when element j starts on a line of depth `cur`, for every start column: element j stays on
 the line or breaks before j + 1; a span is tried in each layout with each continuation (the
 choice of a layout sees the rest of the line).
*>
fn Step* Wrap.step(&self, sz seq, Layout l, sz open, sz j, sz cur)
{
	ulong key = step_key(seq, l, open, j, cur);
	if (try t = self.steps.get(key)) return t;
	if (self.overflow) return self.none;
	Seq* q = &self.seqs[seq];
	sz n = q.elems.len();
	Elem el = self.elems[q.elems[j]];
	bool more = j + 1 < n;
	Step* t = mem::tnew(Step);
	*t = {
		.cells = self.new_cells(), .seq = seq, .open = open, .j = j, .cur = cur, .l = l, .el = el,
		.first_layout = el.kind == SPAN && self.seqs[el.seq].magic ? 2 : 0,
		// the lists inside a list that is on one line are on one line (a list one item per line has its own lines)
		.last_layout = el.kind == SPAN ? (l == INLINE && q.listed ? 0 : 2) : 0,
		.no_layout = el.kind == SPAN && self.seqs[el.seq].listed ? Layout.HANG.ordinal : -1,   // a list is on one line or one item per line
		.more = more,
		.can_break = more && self.allowed(q, j + 1, l),
		.can_stay = more && !self.forced(q, j + 1, l),
		.gap = more ? self.join_w[self.elems[q.elems[j + 1]].first - self.first] : 0,
		.tail = el.kind == SPAN ? self.seqs[el.seq].tail : 0,
	};
	if (self.eager)
	{
		for (sz c = 0; c <= self.w; c++) self.fill(t, c);
		if (self.overflow) return self.none;
	}
	self.steps.set(key, t);
	return t;
}

<* Compute column c of a step. *>
fn void Wrap.fill(&self, Step* t, sz c)
{
	Elem el = t.el;
	// what follows after a break: the same for every column
	if (t.can_break && !t.broken_known)
	{
		sz break_to = self.break_depth(t.seq, t.j + 1, t.open);
		float break_cost = self.cb * self.seqs[t.seq].mults[t.j + 1];
		Step* after = self.step(t.seq, t.l, t.open, t.j + 1, break_to);
		t.broken = break_cost + self.at(after, self.column_at(break_to), &t.broken_end, &t.broken_depth);
		t.broken_known = true;
	}
	if (el.kind == SPAN)
	{
		for (int k = t.first_layout; k <= t.last_layout; k++)
		{
			if (k != t.no_layout && !t.lay[k]) t.lay[k] = self.step(el.seq, (Layout)k, t.cur, 0, t.cur);
		}
	}
	Cell r = { .cost = float::inf, .pick = KNOWN };
	for (int k = t.first_layout; k <= t.last_layout; k++)
	{
		if (k == t.no_layout) continue;
		sz end;
		sz depth = t.cur;
		float cost;
		if (el.kind == SPAN)
		{
			// without the text after it: that is laid out here
			cost = self.at(t.lay[k], c, &end, &depth);
			if (t.tail) cost -= self.text_cost(end, t.tail);
		}
		else
		{
			end = c + el.width;
			cost = self.text_cost(c, el.width);
		}
		sz rest_end = end;
		sz rest_depth = depth;
		char brk;
		if (t.more)
		{
			float best = float::inf;
			if (t.can_stay) best = self.at(self.next_step(t, depth), end + t.gap, &rest_end, &rest_depth);
			if (t.can_break && t.broken < best)
			{
				best = t.broken;
				rest_end = t.broken_end;
				rest_depth = t.broken_depth;
				brk = 1;
			}
			cost += best;
		}
		else if (self.seqs[t.seq].tail)
		{
			// the text glued to the end of the span counts in the choice (span_at takes it off again)
			cost += self.text_cost(end, self.seqs[t.seq].tail);
		}
		if (cost < r.cost) r = { cost, (uint)rest_end, (ushort)min(rest_depth, MAX_DEPTH), KNOWN | brk | (char)(k << 1) };
	}
	t.cells[c] = r;
}

<* The step after t's element when that stays on its line, which is then at `depth`. *>
fn Step* Wrap.next_step(&self, Step* t, sz depth)
{
	for (sz x = 0; x < t.stays; x++) if (t.stay_depth[x] == depth) return t.stay[x];
	Step* next = self.step(t.seq, t.l, t.open, t.j + 1, depth);
	if (t.stays < 4)
	{
		t.stay[t.stays] = next;
		t.stay_depth[t.stays++] = depth;
	}
	return next;
}

<* A span laid out from column c on a line of depth `cur`: its cost, without the text after it (the parent lays that out). *>
fn float Wrap.span_at(&self, sz seq, Layout l, sz cur, sz c, sz* end, sz* depth)
{
	Step* t = self.step(seq, l, cur, 0, cur);
	float cost = self.at(t, c, end, depth);
	return self.seqs[seq].tail ? cost - self.text_cost(*end, self.seqs[seq].tail) : cost;
}

<* Read the chosen breaks of seq (layout l, opener on a line of depth `open`) from column c into `breaks`. *>
fn void Wrap.read(&self, sz seq, Layout l, sz open, sz c, List{bool}* breaks)
{
	Seq* q = &self.seqs[seq];
	sz n = q.elems.len();
	sz cur = open;
	for (sz i = 0; i < n; i++)
	{
		Elem* el = &self.elems[q.elems[i]];
		Step* t = self.step(seq, l, open, i, cur);
		char pick = self.cell(t, min(c, self.w)).pick;
		sz end;
		sz depth = cur;
		if (el.kind == SPAN)
		{
			Layout sl = self.seqs[el.seq].magic ? Layout.STACK : (Layout)((pick >> 1) & 3);
			self.read(el.seq, sl, cur, c, breaks);
			(void)self.span_at(el.seq, sl, cur, c, &end, &depth);
		}
		else
		{
			end = c + el.width;
		}
		if (i + 1 == n) break;
		bool brk = c <= self.w ? (pick & 1) == 1 : self.forced(q, i + 1, l);
		sz next = self.elems[q.elems[i + 1]].first;
		if (brk)
		{
			(*breaks)[next - self.first] = true;
			cur = self.break_depth(seq, i + 1, open);
			c = self.column_at(cur);
		}
		else
		{
			cur = depth;
			c = end + self.join_w[next - self.first];
		}
	}
}

// ---- driver --------------------------------------------------------------------------------

<*
 The breaks chosen for statements seen before in one format() call. The solver is a function
 of its model, so a statement whose model is the same (a later pass, which sees each statement
 again, or one written twice) gets the same breaks without solving it again.
*>
struct WrapMemo
{
	HashMap{String, uint[]} seen;   // the model, written out (see Wrap.model_key) → the tokens after a break
	sz wrapped;                     // statements wrapped (by the solver or from here) since it was last reset
}

fn void WrapMemo.init(&self) => self.seen.init(mem);

fn void WrapMemo.free(&self)
{
	// (the map copies and frees the keys itself)
	self.seen.@each(; String key, uint[] breaks) { alloc::free(mem, breaks.ptr); };
	self.seen.free();
}

<* Re-break the statements that need it (in `reflow`: every statement that spans lines). *>
fn void Fmt.wrap(&self)
{
	self.wrapped_at.clear();
	if (self.cfg.line_breaks == KEEP || self.cfg.max_line_length == 0) return;
	Src* s = self.src;
	sz a = 0;
	while (a < s.len())
	{
		sz b = a;
		while (b + 1 < s.len() && !(self.out[b + 1].nl > 0 && !self.out[b + 1].cont)) b++;
		// a comment at the end of the line is not part of the statement, nor of its length
		sz last = b;
		while (last > a && !s.toks[last].code) last--;
		self.wrap_unit(a, last);
		a = b + 1;
	}
}

fn void Fmt.wrap_unit(&self, sz a, sz b)
{
	if (!self.wants_wrap(a, b)) return;
	self.wrapped_at.push(a);   // (before the @pool: the list's memory is the caller's)
	@pool()
	{
		Wrap w;
		w.init(self, a, b);
		List{bool} breaks;
		breaks.tinit();
		for (sz k = a; k <= b; k++) breaks.push(false);
		w.solve_statement(&breaks);
		self.apply_breaks(&w, &breaks);
		if (self.memo) self.memo.wrapped++;
	};
}

<* Should the statement a..b be (re)wrapped? Statements with comments, compile-time blocks or an open block are left alone. *>
fn bool Fmt.wants_wrap(&self, sz a, sz b)
{
	Src* s = self.src;
	Config* c = self.cfg;
	if (b == a || b - a + 1 > c.wrap_max_tokens) return false;
	bool too_long;
	bool has_init;
	for (sz k = a; k <= b; k++)
	{
		Tok* t = &s.toks[k];
		if (t.type == LBRACE && t.brace == INIT) has_init = true;
		if (!t.code || t.keep || self.out[k].verbatim || t.text.contains("\n") || t.unterminated) return false;
		if (is_ct_open(t.type) || is_ct_end(t.type) || t.type == CT_ELSE || t.type == CT_CASE || t.type == CT_DEFAULT) return false;
		// (the '{' that ends a header, K&R style, opens a block of its own: it is part of the line, not of an open bracket)
		bool block_end = k == b && t.type == LBRACE && t.match != NO && (t.brace == BLOCK || t.brace == BODY) && !s.is_lambda_body(k);
		if (is_opener(t.type) && (t.match == NO || t.match > b) && !block_end) return false;
		// several statements on a line (a table written that way): each pass would only settle one more
		if (t.type == EOS && k < b && (t.encl == NO || t.encl < a)) return false;
		bool eol = k == b || self.out[k + 1].nl > 0;
		if (eol && self.end_col(k) > c.max_line_length) too_long = true;
	}
	// (expand lays an initializer that spans lines out on lines of its own, which moves the block of a header that
	// ends in '{': a header with an initializer is left as written, as it was before such headers were wrapped)
	Tok* last = &s.toks[b];
	bool block_header = last.type == LBRACE && last.match != NO && (last.brace == BLOCK || last.brace == BODY) && !s.is_lambda_body(b);
	if (block_header && has_init && c.one_line_blocks == EXPAND) return false;
	if (c.wraps_only() && !too_long) return false;
	return too_long || c.soft_max_line_length != 0 || !self.fits_as_is(a, b);
}

<* Measure the statement and build its elements. *>
fn void Wrap.init(&self, Fmt* f, sz a, sz b)
{
	Config* c = f.cfg;
	*self = {
		.f = f, .first = a, .last = b, .base = f.out[a].indent,
		.c0 = c.wrap_cost_soft, .c1 = c.wrap_cost_hard, .cb = c.wrap_cost_break,
		.m0 = c.soft_max_line_length, .m1 = c.max_line_length,
	};
	self.join_w.tinit();
	self.find_statements();
	for (sz k = a; k <= b; k++)
	{
		// an alignment gap counts as normal spacing: once the statement wraps it is not aligned anyway
		Out* o = &f.out[k];
		String j = k == a ? "" : o.nl == 0 && !o.anchor ? o.spacing : f.joined_spacing(k);
		// a tab in an alignment gap: its width where it is now
		self.join_w.push(j.contains("\t") ? text_width(j, f.prefix(k), c.tab_width) - f.prefix(k) : text_width(j, 0, 1));
	}
	// enough columns that no element of the statement ever starts past the table
	sz total = f.indent_width(self.base);
	for (sz k = a; k <= b; k++) total += text_width(f.src.toks[k].text, 0, c.tab_width) + self.join_w[k - a];
	self.w = max(c.max_line_length + SLACK_COLUMNS, total + 1);
	self.elems.tinit();
	self.seqs.tinit();
	self.top = self.build(a, b, 0);
	self.set_tails(self.top, 0);
	self.steps.tinit();
	self.none = mem::tnew(Step);
	*self.none = { .cells = self.new_cells() };
	foreach (&x : self.none.cells) *x = { .cost = float::inf, .pick = KNOWN };
}

<*
 Could the steps take more than MAX_CELLS? A step is a sequence element under one of three layouts,
 at an opener depth and a line depth, and each level of brackets adds at most two to a depth.
*>
fn bool Wrap.may_overflow(&self)
{
	sz elements;
	sz nesting;
	foreach (&q : self.seqs)
	{
		elements += q.elems.len();
		nesting = max(nesting, q.depth);
	}
	sz depths = 2 * nesting + 2;
	if (depths > MAX_DEPTH) return true;
	return elements * 3 * depths * depths > MAX_CELLS / (self.w + 1) - 1;
}

<* Choose the line breaks: the optimal layout, or filled lines if the tables would be too big. *>
fn void Wrap.solve_statement(&self, List{bool}* breaks)
{
	sz start = self.f.indent_width(self.base);
	if ((sz)self.elems.len() * 3 * (self.w + 1) <= MAX_CELLS)
	{
		WrapMemo* memo = self.f.memo;
		String key = memo ? self.model_key(start) : "";
		uint[]? known = memo ? memo.seen.get(key) : NOT_FOUND~;
		if (try known)
		{
			// (an overflow is a function of the model as well: it is not tried again)
			if (known.len == 1 && known[0] == OVERFLOWED) return self.first_fit(start, breaks);
			foreach (k : known) (*breaks)[k] = true;
			return;
		}
		self.eager = self.may_overflow();
		// (eager: this makes every step, and so finds an overflow before anything is read)
		(void)self.step(self.top, INLINE, 0, 0, 0);
		List{uint} at;
		at.tinit();
		if (self.overflow)
		{
			at.push(OVERFLOWED);
		}
		else
		{
			self.read(self.top, INLINE, 0, start, breaks);
			foreach (k, b : *breaks) if (b) at.push((uint)k);
		}
		if (memo != null) memo.seen.set(key, at.to_array(mem));
		if (!self.overflow) return;
	}
	self.first_fit(start, breaks);
}

// a memo entry for a statement too big for the tables (no break index is that large)
const uint OVERFLOWED = uint::max;

<* Everything the solver reads, written out: the same key means the same breaks. *>
fn String Wrap.model_key(&self, sz start)
{
	DString d;
	d.tinit();
	put(&d, { start, self.w, self.base.levels, self.top, self.elems.len(), self.seqs.len() });
	d.append(self.base.extra);
	d.append('|');
	foreach (el : self.elems)
	{
		sz rel = el.first - self.first;
		bool list = rel > 0 && self.list_comma(el.first);   // (only asked of a point: never the first token)
		put(&d, { el.kind.ordinal, rel, el.width, el.seq, self.join_w[rel], list ? 1 : 0 });
	}
	foreach (&q : self.seqs)
	{
		bool brace = q.elems.len() && self.f.src.toks[self.elems[q.elems[0]].first].type == LBRACE;
		put(&d, { q.elems.len(), q.tail, q.magic ? 1 : 0, q.frozen ? 1 : 0, brace ? 1 : 0, q.listed ? 1 : 0 });
		foreach (j, e : q.elems) put(&d, { e, q.points[j].ordinal, (sz)bitcast(q.mults[j], uint) });
	}
	return d.str_view();
}

fn void put(DString* d, sz[] values) @local
{
	foreach (x : values)
	{
		uint v = (uint)x;
		d.append((String)((char*)&v)[:4]);
	}
}

<* Write the chosen breaks into the layout, and decide the spacing again as the next run will see it. *>
fn void Fmt.apply_breaks(&self, Wrap* w, List{bool}* breaks)
{
	Src* s = self.src;
	sz a = w.first;
	sz b = w.last;
	List{sz} depth;
	depth.tinit();
	w.depths(breaks, &depth);
	for (sz k = a + 1; k <= b; k++)
	{
		Out* o = &self.out[k];
		bool brk = (*breaks)[k - a];
		o.nl = brk ? 1 : 0;
		if (brk)
		{
			o.cont = true;
			o.indent = w.base.deeper(depth[k - a]);
		}
		o.anchor = false;
		s.toks[k].nl = o.nl;   // the spacing rules look at line breaks
	}
	for (sz k = a + 1; k <= b; k++)
	{
		if ((*breaks)[k - a]) continue;
		String gap = s.gap(k);
		self.out[k].spacing = gap.contains("\n") ? self.joined_spacing(k) : self.apply(k, s.space_rule(k, self.cfg), gap);
	}
	// line starts moved: recompute which line each token is on
	for (sz k = a; k <= b; k++) self.out[k].line_tok = k == a || self.out[k].nl > 0 ? k : self.out[k - 1].line_tok;
}

<* A statement already on one line, with no trailing comma to stack: the solver would leave it so. *>
fn bool Fmt.fits_as_is(&self, sz a, sz b)
{
	Src* s = self.src;
	for (sz k = a + 1; k <= b; k++)
	{
		if (self.out[k].nl > 0) return false;
		if (self.cfg.magic_comma && is_closer(s.toks[k].type) && s.toks[k - 1].type == COMMA) return false;
	}
	return true;
}

<* Output column after token k with the current spacing. *>
fn sz Fmt.end_col(&self, sz k)
{
	sz col = self.prefix(k);
	if (k != self.out[k].line_tok) col = text_width(self.gap_text(k), col, self.cfg.tab_width);
	return text_width(self.src.toks[k].text, col, self.cfg.tab_width);
}

<* The spacing of gap k if the line break before token k is removed. *>
fn String Fmt.joined_spacing(&self, sz k)
{
	Space rule = self.src.space_rule(k, self.cfg);
	if (rule == KEEP)
	{
		// there was no spacing to keep: take what the stdlib writes most often here
		Config strict = *self.cfg;
		strict.spacing = STRICT;
		rule = self.src.space_rule(k, &strict);
	}
	if (rule == KEEP)
	{
		// nothing known about this context: parentheses and brackets hug, anything else gets a space
		TokenType p = self.src.toks[k - 1].type;
		TokenType n = self.src.toks[k].type;
		bool hug = p == LPAREN || p == LBRACKET || n == RPAREN || n == RBRACKET;
		rule = hug ? Space.NONE : Space.ONE;
	}
	return self.apply(k, rule, " ");
}

<*
 Indent level of each wrapped line, as layout will see it on the next run: a line broken inside
 brackets is one level deeper than the line its innermost open bracket is on (a closer at that
 line's level); a line broken outside brackets is one level deeper than the statement
 (a new element of an enclosing list: at its level).
*>
fn void Wrap.depths(&self, List{bool}* breaks, List{sz}* out)
{
	Src* s = self.f.src;
	out.clear();
	sz line_depth = 0;
	List{sz} opener_depth;
	opener_depth.tinit();
	for (sz k = self.first; k <= self.last; k++)
	{
		sz i = k - self.first;
		if (k > self.first && (*breaks)[i])
		{
			sz e = s.toks[k].encl;
			if (e == NO || e < self.first)
			{
				line_depth = self.list_comma(k) ? 0 : 1;
			}
			else
			{
				sz d = opener_depth[e - self.first];
				bool item = s.toks[k - 1].type == COMMA || k - 1 == e || is_closer(s.toks[k].type);
				// in a `{ … }` list a new item is a line of its own; the rest of an item goes deeper
				bool list = s.toks[e].type == LBRACE;
				line_depth = is_closer(s.toks[k].type) ? d : list && !item ? d + 2 : d + 1;
			}
		}
		out.push(line_depth);
		opener_depth.push(line_depth);
	}
}

// ---- filling, for statements too big for the tables ------------------------------------------

<* Fill the lines: when one gets too long, break at its outermost point (the last of those). *>
fn void Wrap.first_fit(&self, sz start, List{bool}* breaks) => @pool()
{
	foreach (&x : *breaks) *x = false;
	sz pending = NO;   // where the current line can still break: its outermost point so far
	for (sz k = self.first + 1; k <= self.last + 1; k++)
	{
		bool end = k > self.last;
		if (!end)
		{
			Point p = self.point_kind(k);
			if (p == NONE || p == CLOSE || self.blocked(k)) continue;
		}
		// the line runs up to token k - 1: too long, so break at the point kept
		if (pending != NO && self.end_column(breaks, start, k - 1) > self.m1)
		{
			(*breaks)[pending - self.first] = true;
			pending = NO;
		}
		if (!end && (pending == NO || self.nesting(k) <= self.nesting(pending))) pending = k;
	}
}

<* How many brackets of the statement enclose token k. *>
fn sz Wrap.nesting(&self, sz k)
{
	sz n;
	for (sz e = self.f.src.toks[k].encl; e != NO && e >= self.first; e = self.f.src.toks[e].encl) n++;
	return n;
}

<* Column after token k with these breaks. *>
fn sz Wrap.end_column(&self, List{bool}* breaks, sz start, sz k) => @pool()
{
	List{sz} depth;
	depth.tinit();
	self.depths(breaks, &depth);
	sz col = start;
	for (sz j = self.first; j <= k; j++)
	{
		sz i = j - self.first;
		if (j > self.first) col = (*breaks)[i] ? self.f.indent_width(self.base.deeper(depth[i])) : col + self.join_w[i];
		col += text_width(self.f.src.toks[j].text, 0, self.f.cfg.tab_width);
	}
	return col;
}

fn Point Wrap.point_kind(&self, sz k)
{
	Point p = self.point_before(k);
	if (p != NONE) return p;
	TokenType prev = self.f.src.toks[k - 1].type;
	if (is_opener(prev)) return OPEN;
	return is_closer(self.f.src.toks[k].type) ? Point.CLOSE : Point.NONE;
}

// the most table cells a statement may take (elements × layouts × columns)
const sz MAX_CELLS = 8_000_000;
