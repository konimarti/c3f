module c3f;
import c3::lexer, std::collections::list;

<* Indentation of an output line: `levels` indent units, then `extra` copied whitespace. *>
struct Indent
{
	sz     levels;
	String extra;
}

fn Indent Indent.deeper(self, sz by = 1) => { self.levels + by, self.extra };

<* What is written in the gap before a token. *>
struct Out
{
	sz     nl;          // newlines (0: the token stays on the line)
	Indent indent;      // when nl > 0, or for the first token
	String spacing;      // when nl == 0
	bool   verbatim;    // copy the source gap
	bool   anchor;      // alignment candidate (decided in align.c3)
	bool   cont;        // a continuation line: it belongs to the statement above
	sz     line_tok;    // first token of the output line
	sz     col;         // output column where the token starts (before alignment)
	String[] pieces;    // a string literal written as several (`wrap_rewrite`): the text of each
	Indent piece_indent; // the indent of the lines after the first piece
}

enum FrameKind : char { ROOT, BRACE, CT, CASE }

<* An indentation level: a '{' block, a compile-time block or a case region. *>
struct Frame
{
	FrameKind kind;
	sz        opener;     // '{', $if/$for/$foreach/$switch, or the case label
	sz        owner;      // CASE: the switch '{' or $switch
	sz        anchor;     // the '{' whose direct content is indented here (NO at top level)
	Indent    base;       // indent of the opener's line
	Indent    content;    // indent of lines directly inside
	Indent    head;       // indent of the last line that started a statement
	String    head_src;   // that line's source indentation
	bool      has_head;
}

struct Fmt
{
	Src*        src;
	Config*     cfg;
	List{Out}   out;
	List{Frame} frames;
	List{sz}    after;    // while aligning: output column after each token
	List{sz}    ct_before; // ct_before[k]: the compile-time body starts (see is_ct_body_start) before token k
	WrapMemo*   memo;     // breaks of statements wrapped before (null: none kept)
	List{sz}    wrapped_at; // a token of each statement wrapped and each string split
}

fn void Fmt.init(&self, Src* src, Config* cfg)
{
	*self = { .src = src, .cfg = cfg };
	self.out.tinit();
	self.frames.tinit();
	self.ct_before.tinit();
	self.wrapped_at.tinit();
}

fn Tok* Fmt.tok(&self, sz i) @inline => &self.src.toks[i];

// ---- line breaks ---------------------------------------------------------------------------

fn void Fmt.breaks(&self)
{
	Src* s = self.src;
	self.ct_before.clear();
	self.ct_before.reserve(s.len() + 1);
	sz starts = 0;
	for (sz k = 0; k < s.len(); k++)
	{
		self.ct_before.push(starts);
		if (is_ct_body_start(s.toks[k].type)) starts++;
	}
	self.ct_before.push(starts);
	Config* c = self.cfg;
	self.out.clear();
	self.out.reserve(s.len());
	// every attempt starts from the source's line breaks (wrapping changes Tok.nl)
	foreach (&t : s.toks) t.nl = t.src_nl;
	for (sz i = 0; i < s.len(); i++) self.out.push({ .nl = i == 0 ? 0 : s.toks[i].nl });
	for (sz i = 1; i < s.len(); i++)
	{
		Tok* t = &s.toks[i];
		Out* o = &self.out[i];
		if (t.keep)
		{
			o.verbatim = true;
			continue;
		}
		if (o.nl > c.max_blank_lines + 1) o.nl = c.max_blank_lines + 1;
		if (o.nl > 1 && c.trim_block_blanks && (s.toks[i - 1].type == LBRACE || t.type == RBRACE)) o.nl = 1;
		if (s.toks[i - 1].type == LINE_COMMENT && o.nl == 0) o.nl = 1;
	}
	sz for_colon = NO;   // the ':' that ends the header of the `$for` being passed (NO: none)
	for (sz i = 0; i < s.len(); i++)
	{
		Tok* t = &s.toks[i];
		switch (t.type)
		{
			case LBRACE: self.brace_breaks(i);
			case ELSE: self.else_break(i);
			case WHILE: self.while_break(i);
			case CT_FOR: for_colon = s.header_colon(i, false, semicolons: true);
			default:
		}
		if (c.one_line_blocks == EXPAND && !self.fixed(i))
		{
			self.expand_breaks(i, for_colon != NO && i < for_colon);
		}
		if (c.top_level_decls == BLANK) self.decl_break(i);
		if (c.top_level_decls == LINE) self.toplevel_break(i);
		if (c.compile_time_body == LINE) self.ct_body_break(i);
		self.after_endif_break(i);
	}
	if (c.one_line_blocks == EXPAND)
	{
		for (sz o = 0; o < s.len(); o++) if (s.toks[o].type == LBRACE) self.break_initializer(o);
	}
	self.symmetric_closers();
	self.generic_joins();
	self.token_joins();
	// the spacing rules look at line breaks: let them see these, as the next run will
	for (sz i = 1; i < s.len(); i++) s.toks[i].nl = self.out[i].nl;
}

<* A statement after a `$endif` starts a line of its own. *>
fn void Fmt.after_endif_break(&self, sz i)
{
	Src* s = self.src;
	if (i == 0 || s.toks[i - 1].type != CT_ENDIF) return;
	Tok* t = &s.toks[i];
	if (!t.code || t.type == RBRACE || t.type == ELSE || t.type == EOS || t.type == COMMA) return;
	if (self.fixed(i) || self.out[i].nl != 0) return;
	self.out[i].nl = 1;
}

<* A compile-time construct whose body starts a line of its own in the `line` mode. *>
fn bool is_ct_body_start(TokenType t) => t == CT_IF || t == CT_ELSE || t == CT_FOR || t == CT_FOREACH || t == CT_CASE || t == CT_DEFAULT;

<*
 Joins of single tokens: a token that the source broke off the line before it is put back on that line where the
 layout leaves no reason for the break: the closer of an empty `{}`, a declaration's name after its type, and a
 statement's ';'. Each joins only its own token, so the order of the three does not matter.
*>
fn void Fmt.token_joins(&self)
{
	Src* s = self.src;
	for (sz i = 1; i < s.len(); i++)
	{
		if (self.fixed(i) || self.fixed(i - 1)) continue;
		Tok* t = &s.toks[i];
		Tok* p = &s.toks[i - 1];
		// an empty pair of braces: `{}`
		if (s.is_empty_closer(i))
		{
			self.out[i].nl = 0;
			continue;
		}
		// a declaration's name after a type-ending token, when followed by ';', '=' or ','
		if (t.type == IDENT && t.code && self.out[i].nl != 0 && i + 1 < s.len() && p.code)
		{
			bool type_end = is_base_type(p.type) || p.type == TYPE_IDENT || p.type == RBRACKET || p.type == QUESTION
				|| (p.type == RBRACE && p.match != NO && s.toks[p.match].brace == GENERIC) || (p.type == STAR && s.is_type_star(i - 1));
			TokenType n = s.toks[i + 1].type;
			if (type_end && (n == EOS || n == EQ || n == COMMA))
			{
				self.out[i].nl = 0;
				continue;
			}
		}
		// a statement's ';' after code on the previous line
		if (s.is_statement_semi(i) && t.code && self.out[i].nl != 0 && p.code && !is_comment_type(p.type))
		{
			self.out[i].nl = 0;
		}
	}
}

<* Strict: the arguments of a generic type are tight, on one line: a line break inside `Aa{ ... }` is joined. *>
fn void Fmt.generic_joins(&self)
{
	Src* s = self.src;
	if (self.cfg.spacing != STRICT) return;
	for (sz o = 0; o < s.len(); o++)
	{
		Tok* t = &s.toks[o];
		if (t.type != LBRACE || t.brace != GENERIC || t.match == NO || self.fixed(o) || self.fixed(t.match)) continue;
		for (sz k = o + 1; k <= t.match; k++)
		{
			if (self.out[k].nl == 0 || !s.toks[k].code || !s.toks[k - 1].code || is_comment_type(s.toks[k - 1].type)) continue;
			self.out[k].nl = 0;
		}
	}
}

<* A '}' that closes a brace whose contents start on a line of their own starts a line too (the brace pair is symmetric). *>
fn void Fmt.symmetric_closers(&self)
{
	Src* s = self.src;
	for (sz o = 0; o + 1 < s.len(); o++)
	{
		Tok* t = &s.toks[o];
		if (t.type != LBRACE || t.match == NO || t.match <= o + 1 || self.fixed(o) || self.fixed(t.match)) continue;
		if (t.brace == BLOCK || t.brace == BODY || t.brace == GENERIC) continue;
		if (self.out[o + 1].nl == 0 || !s.toks[o + 1].code) continue;
		if (self.out[t.match].nl == 0 && s.toks[t.match - 1].code && !is_comment_type(s.toks[t.match - 1].type)) self.out[t.match].nl = 1;
	}
}

fn bool Fmt.fixed(&self, sz i) @inline => i >= self.src.len() || self.src.toks[i].keep;

fn void Fmt.brace_breaks(&self, sz o)
{
	Src* s = self.src;
	Tok* t = &s.toks[o];
	if (t.brace != BLOCK && t.brace != BODY) return;
	sz m = t.match;
	if (m == NO || o == 0 || self.fixed(o) || self.fixed(m)) return;
	bool content = m > o + 1;
	// (expand: a block or a type body on one line is written on several; an empty one only gets its brace placed)
	bool expand = self.cfg.one_line_blocks == EXPAND;
	// (a block with a compile-time body that the line mode will split is multi-line too, as it is on the next run)
	bool ct_split = self.cfg.compile_time_body == LINE && self.ct_before[m] > self.ct_before[o + 1];
	bool multi = s.toks[m].line > t.line || expand || ct_split;
	if (!multi) return;
	// a lambda body or a block inside an expression keeps its brace where it is
	bool in_expression = t.encl != NO && s.toks[t.encl].type != LBRACE;
	if (in_expression || s.is_lambda_body(o))
	{
		// nothing
	}
	else if (self.cfg.brace_style == ALLMAN || (self.cfg.brace_style == LINUX && s.is_function_body(o)))
	{
		// (the brace of a `$else` stays where it was written; K&R and linux braces join it to the `$else`)
		if (self.out[o].nl == 0 && s.type_at(s.prev_code(o)) != CT_ELSE) self.out[o].nl = 1;
	}
	else if (self.out[o].nl > 0 && !is_comment_type(s.toks[o - 1].type) && !s.starts_statement(o))
	{
		self.out[o].nl = 0;
	}
	if (!content) return;
	// the content starts on a line of its own; a comment after the '{' stays on its line,
	// unless code follows it there (`{ /* c */ x;`: the block would not open)
	sz k = o + 1;
	while (k < m && !s.toks[k].code && self.out[k].nl == 0) k++;
	bool code_follows = k == o + 1 || (k < m && self.out[k].nl == 0);
	if (self.out[o + 1].nl == 0 && code_follows && !self.fixed(o + 1)) self.out[o + 1].nl = 1;
	if (self.out[m].nl == 0) self.out[m].nl = 1;
}

<*
 Only with `c3f_one_line_blocks = expand`: one statement per line, and one member per line in a type body.
 `i` is the token whose end a break may follow; `in_for_header` tells that it is in a `$for` header.
*>
fn void Fmt.expand_breaks(&self, sz i, bool in_for_header)
{
	Src* s = self.src;
	Tok* t = &s.toks[i];
	switch (t.type)
	{
		case EOS:
			// not in a `for (;;)` or `$for` header; a statement of a body is what ends here
			if (in_for_header || (t.encl != NO && s.toks[t.encl].type != LBRACE)) return;
			self.break_after(i);
		case RBRACE:
			if (t.match == NO) return;
			Tok* o = &s.toks[t.match];
			// a block or a type body, not a lambda or a block in an expression
			if ((o.brace != BLOCK && o.brace != BODY) || s.is_lambda_body(t.match)) return;
			if (o.encl != NO && s.toks[o.encl].type != LBRACE) return;
			self.break_after(i);
		case COMMA:
			// a member of an enum body
			if (t.encl != NO && s.toks[t.encl].type == LBRACE && s.toks[t.encl].brace == BODY) self.break_after(i);
		case CT_ELSE: case CT_ENDIF: case CT_ENDFOR: case CT_ENDFOREACH: case CT_ENDSWITCH:
			self.break_after(i);
		case CT_IF: case CT_FOR: case CT_FOREACH: case CT_SWITCH:
			// the header's ':' ends the line (the bodies of a `$case` may stay on its line)
			self.header_break(i);
		case FAULTDEF:
			self.break_faultdef(i);
		default:
	}
}

<* A line break before token i, if code precedes it on its line. *>
fn void Fmt.break_before(&self, sz i)
{
	Src* s = self.src;
	if (i == 0 || self.fixed(i) || self.out[i].nl > 0 || !s.toks[i].code || !s.toks[i - 1].code) return;
	self.out[i].nl = 1;
}

<* A line break after token i, if code follows it on its line (a comment after it stays). *>
fn void Fmt.break_after(&self, sz i)
{
	Src* s = self.src;
	sz n = i + 1;
	if (n >= s.len() || self.out[n].nl > 0 || self.fixed(n) || !s.toks[n].code) return;
	TokenType nt = s.toks[n].type;
	if (is_closer(nt) || nt == EOS || nt == COMMA) return;
	// the `else` of the statement that has just ended stays after a block, and so does the `while` of a `do`
	if (s.toks[i].type == RBRACE && nt == ELSE) return;
	if (s.toks[i].type == RBRACE && nt == WHILE)
	{
		sz open = s.toks[i].match;
		if (open != NO && s.type_at(s.prev_code(open)) == DO) return;
	}
	self.out[n].nl = 1;
}

<* One member per line in `faultdef A, B;` (a single one stays on its line). *>
fn void Fmt.break_faultdef(&self, sz f)
{
	Src* s = self.src;
	sz last = f;
	sz commas;
	for (sz k = f + 1; k < s.len() && s.toks[k].fault_member; k++)
	{
		if (s.toks[k].type == COMMA && s.toks[k].encl == s.toks[f].encl) commas++;
		last = k;
	}
	if (commas == 0) return;
	self.break_after(f);
	for (sz k = f + 1; k <= last; k++)
	{
		if (s.toks[k].type == COMMA && s.toks[k].encl == s.toks[f].encl && !self.fixed(k)) self.break_after(k);
	}
}

<*
 The elements of an initializer list that spans lines start on a line after its '{', and its '}' is on a
 line of its own after a trailing comma; a list on one line is left alone.
*>
fn void Fmt.break_initializer(&self, sz o)
{
	Src* s = self.src;
	Tok* t = &s.toks[o];
	sz m = t.match;
	if (t.brace != INIT || m == NO || m <= o + 1 || self.fixed(m)) return;
	// on several lines, in the source or after the breaks made inside it
	bool multi = s.toks[m].line != t.line;
	for (sz k = o + 1; k <= m && !multi; k++) multi = self.out[k].nl > 0;
	if (!multi) return;
	self.break_after(o);
	sz p = s.prev_code(m);
	if (s.type_at(p) == COMMA && self.out[m].nl == 0 && !self.fixed(m)) self.out[m].nl = 1;
}

<* The `while` after the body of a `do`: on the line of the '}' or on a line of its own (c3f_while_style). *>
fn void Fmt.while_break(&self, sz w)
{
	Src* s = self.src;
	if (w == 0 || self.cfg.while_style == KEEP || self.fixed(w) || s.toks[w - 1].type != RBRACE) return;
	sz open = s.toks[w - 1].match;
	if (open == NO || s.type_at(s.prev_code(open)) != DO) return;
	self.keyword_line(w, self.cfg.while_style == OWN_LINE, self.cfg.while_style == SAME_LINE);
}

<* A keyword that starts its own line (`own_line`), or follows the '}' on the same line (`same_line`). *>
fn void Fmt.keyword_line(&self, sz i, bool own_line, bool same_line)
{
	if (own_line && self.out[i].nl == 0) self.out[i].nl = 1;
	if (same_line) self.out[i].nl = 0;
}

fn void Fmt.else_break(&self, sz e)
{
	Src* s = self.src;
	if (e == 0 || self.fixed(e) || s.toks[e - 1].type != RBRACE) return;
	// `if (x) { a; } else { b; }` on one line stays as it is (unless the block was just expanded)
	sz open = s.toks[e - 1].match;
	if (open == NO || (s.toks[open].line == s.toks[e - 1].line && self.out[e - 1].nl == 0
		&& (self.cfg.one_line_blocks != EXPAND || self.out[open].nl == 0))) return;
	ElseStyle style = self.cfg.else_style;
	if (style == FOLLOW) style = self.cfg.brace_style == ALLMAN ? ElseStyle.OWN_LINE : ElseStyle.SAME_LINE;
	self.keyword_line(e, style == OWN_LINE, style == SAME_LINE);
}

<* Does token c close a block or body at the top level (`fn f() { … }`, `struct S { … }`)? *>
fn bool Src.closes_top_level_body(&self, sz c) @inline
{
	Tok* p = &self.toks[c];
	// (a closer's encl is its own opener: the opener tells whether it is at top level)
	return p.type == RBRACE && p.match != NO && self.toks[p.match].encl == NO && (self.toks[p.match].brace == BLOCK || self.toks[p.match].brace == BODY);
}

<* A token that cannot start a declaration after a body: `else`, a statement end, a closer, a comma. *>
fn bool is_not_a_declaration_start(TokenType t) => t == ELSE || t == EOS || t == RBRACE || t == COMMA;

<* At least one blank line after a top-level function or type body. *>
fn void Fmt.decl_break(&self, sz i)
{
	Src* s = self.src;
	if (i == 0 || self.fixed(i) || self.out[i].nl != 1) return;
	if (!s.closes_top_level_body(i - 1) || is_not_a_declaration_start(s.toks[i].type)) return;
	self.out[i].nl = 2;
}

<* Break after the ':' that ends the header of compile-time construct i (`$if x:`, `$for …:`, `$case 1:`). *>
fn void Fmt.header_break(&self, sz i)
{
	Src* s = self.src;
	Tok* t = &s.toks[i];
	sz colon = s.header_colon(i, t.type == CT_FOREACH, semicolons: t.type == CT_FOR);
	if (colon != NO && !self.fixed(colon)) self.break_after(colon);
}

<* The body of a `$if`, `$else`, `$for`, `$foreach`, `$case` or `$default` starts a line of its own. *>
fn void Fmt.ct_body_break(&self, sz i)
{
	Src* s = self.src;
	Tok* t = &s.toks[i];
	switch (t.type)
	{
		case CT_ELSE:
			self.break_before(i);
			self.break_after(i);
		case CT_ENDIF: case CT_ENDFOR: case CT_ENDFOREACH: case CT_ENDSWITCH:
			self.break_before(i);
		case CT_CASE: case CT_DEFAULT: case CT_IF: case CT_FOR: case CT_FOREACH:
			self.header_break(i);
		default:
	}
}

<* A declaration at the top level starts a line of its own, after the '}' of a block or body or the ';' of a statement. *>
fn void Fmt.toplevel_break(&self, sz i)
{
	Src* s = self.src;
	if (i == 0 || self.fixed(i) || self.out[i].nl != 0) return;
	Tok* t = &s.toks[i];
	if (!t.code || t.encl != NO) return;
	if (is_not_a_declaration_start(t.type)) return;
	Tok* p = &s.toks[i - 1];
	if (!p.code || self.fixed(i - 1)) return;
	bool after_decl = (p.type == EOS && p.encl == NO) || s.closes_top_level_body(i - 1);
	if (after_decl) self.out[i].nl = 1;
}

// ---- indentation and spacing ---------------------------------------------------------------

fn Frame* Fmt.top(&self) @inline => &self.frames[^1];

fn bool is_ct_end(TokenType t) => t == CT_ENDIF || t == CT_ENDFOR || t == CT_ENDFOREACH || t == CT_ENDSWITCH;

fn bool is_case_label(TokenType t) => t == CASE || t == DEFAULT || t == CT_CASE || t == CT_DEFAULT;

fn void Fmt.layout(&self)
{
	Src* s = self.src;
	Config* c = self.cfg;
	self.frames.clear();
	self.frames.push({ .kind = ROOT, .opener = NO, .owner = NO, .anchor = NO });
	sz col;
	for (sz i = 0; i < s.len(); i++)
	{
		Tok* t = &s.toks[i];
		Out* o = &self.out[i];
		bool line_start = i == 0 || o.nl > 0;
		// a damaged place ended before this token: its open blocks are not this one's
		if (t.cut) while (self.frames.len() > 1) self.frames.pop()!!;

		// frames that end or change at this token
		bool closes, ct_else, case_line;
		if (t.type == RBRACE && t.match != NO)
		{
			while (self.top().kind == CASE && self.top().owner == t.match) self.frames.pop()!!;
			closes = self.unwind_to(BRACE, t.match);
		}
		else if (is_ct_end(t.type) && t.match != NO)
		{
			while (self.top().kind == CASE && self.top().owner == t.match) self.frames.pop()!!;
			closes = self.unwind_to(CT, t.match);
		}
		else if (t.type == CT_ELSE && t.match != NO)
		{
			ct_else = self.top().kind == CT && self.top().opener == t.match;
		}
		else if (is_case_label(t.type) && t.parent != NO)
		{
			while (self.top().kind == CASE && self.top().owner == t.parent) self.frames.pop()!!;
			case_line = self.top().opener == t.parent;
		}
		Frame* f = self.top();

		if (line_start)
		{
			o.line_tok = i;
			if (o.verbatim)
			{
				o.indent = { 0, s.line_indent(t.line) };
			}
			else if (self.flush_directive(i))
			{
				o.indent = {};
			}
			else if (closes || ct_else)
			{
				o.indent = f.base;
			}
			else if (case_line)
			{
				o.indent = f.content;
			}
			else
			{
				o.indent = self.indent_for(i, f);
			}
			col = self.indent_width(o.indent);
		}
		else
		{
			o.line_tok = self.out[i - 1].line_tok;
			if (!o.verbatim) self.space(i);
			col = text_width(o.verbatim ? s.gap(i) : o.spacing, col, c.tab_width);
		}
		o.col = col;
		// a case body that starts on the label's line: the lines below align under it
		if (c.case_continuation == ALIGN && !line_start && f.kind == CASE && s.toks[i - 1].label && t.code && t.type != LBRACE)
		{
			sz from = s.line_start[t.line - 1];
			f.content = { f.base.levels, f.base.extra.tconcat(spaces(col - self.indent_width(f.base))) };
			// (`keep` continuation: only what the source indents past that first token stays)
			f.head = f.content;
			f.head_src = spaces(text_width(s.text[from:t.start - from], 0, c.tab_width));
			f.has_head = true;
		}
		// as written: the lines of a comment may move
		col = text_width(t.type == BLOCK_COMMENT || t.type == CONTRACT ? self.token_text(i) : t.text, col, c.tab_width);

		// frames that start at this token
		// a `{` that ends a continuation line of a header (K&R and linux braces) opens a block of the statement,
		// whose frame is based on the line the statement started on, not on the continuation line
		bool block = t.type == LBRACE && (t.brace == BLOCK || t.brace == BODY) && o.nl == 0 && !s.is_lambda_body(i);
		Indent line = block && self.out[o.line_tok].cont && f.has_head ? f.head : self.out[o.line_tok].indent;
		if (closes)
		{
			self.frames.pop()!!;
		}
		else if (t.type == LBRACE && (t.match != NO || t.dangling) && self.opens_lines(i))
		{
			Indent content = t.is_switch && c.case_indent == FLUSH ? line : line.deeper();
			self.frames.push({ .kind = BRACE, .opener = i, .owner = NO, .anchor = i, .base = line, .content = content });
		}
		else if (is_ct_open(t.type) && t.match != NO)
		{
			// a column-0 directive inside a block adds no level
			Indent content = self.flush_directive(i) ? f.content : self.ct_content(i, line);
			// the header line is the frame's head: its own continuation lines indent from it
			self.frames.push({ .kind = CT, .opener = i, .owner = NO, .anchor = f.anchor, .base = line, .content = content,
				.head = line, .head_src = s.indent_of(i), .has_head = true });
		}
		else if (case_line)
		{
			bool ct = t.type == CT_CASE || t.type == CT_DEFAULT;
			Indent content = ct ? self.ct_content(i, line) : line.deeper();
			self.frames.push({ .kind = CASE, .opener = i, .owner = t.parent, .anchor = f.anchor, .base = line,
				.content = content, .head = line, .head_src = s.indent_of(i), .has_head = true });
		}
	}
}

<*
 Is there a frame of this kind opened at `opener`? Then the frames above it end here as well
 (`{ $if } $endif`: the '}' ends the `$if` inside it). The frame itself is the top afterwards.
*>
fn bool Fmt.unwind_to(&self, FrameKind kind, sz opener)
{
	// frames are pushed in source order: below one opened before `opener` there is none of it
	for (sz k = self.frames.len() - 1; k > 0 && self.frames[k].opener >= opener; k--)
	{
		if (self.frames[k].kind != kind || self.frames[k].opener != opener) continue;
		while (self.frames.len() - 1 > k) self.frames.pop()!!;
		return true;
	}
	return false;
}

<* `$if`/`$else`/`$endif`… written at column 0 inside a block (keep mode): it stays there. *>
fn bool Fmt.flush_directive(&self, sz i)
{
	Src* s = self.src;
	Tok* t = &s.toks[i];
	// (one that did not start its line in the source, as in `{ $if x: a(); $endif }`, has no column to keep)
	if (self.cfg.compile_time_indent != KEEP || (i > 0 && self.out[i].nl == 0) || t.encl == NO || t.src_nl == 0) return false;
	if (!is_ct_open(t.type) && !is_ct_end(t.type) && t.type != CT_ELSE) return false;
	return s.indent_of(i).len == 0;
}

<*
 Content indent of a compile-time block whose header is token h on a line indented `line`:
 `keep` follows the source (is the first line of the body indented deeper than the header?).
*>
fn Indent Fmt.ct_content(&self, sz h, Indent line)
{
	switch (self.cfg.compile_time_indent)
	{
		case INDENT: return line.deeper();
		case FLUSH: return line;
		case KEEP:
			Src* s = self.src;
			// the body starts after the header's ':' (a header may go on over lines)
			sz body = h + 1;
			for (sz k = h + 1; k < s.len() && k != s.toks[h].match; k++)
			{
				Tok* t = &s.toks[k];
				if (t.encl != s.toks[h].encl) continue;
				if (t.label) body = k + 1;
				if (t.label || t.type == EOS || t.type == LBRACE) break;
			}
			// the first source line of the body at the header's own level (a line inside a
			// bracket opened in the body is indented by that bracket)
			for (sz k = body; k < s.len() && k != s.toks[h].match; k++)
			{
				Tok* t = &s.toks[k];
				if (is_opener(t.type) && t.match != NO && t.src_nl == 0)
				{
					k = t.match;
					continue;
				}
				// (a line kept as written does not move with the header: it says nothing)
				if (t.src_nl == 0 || t.encl != s.toks[h].encl || t.keep) continue;
				if (is_ct_end(t.type) || t.type == CT_ELSE) return line;
				sz tw = self.cfg.tab_width;
				bool deeper = text_width(s.indent_of(k), 0, tw) > text_width(s.indent_of(h), 0, tw);
				return deeper ? line.deeper() : line;
			}
			return line;
	}
}

<* Does the '{' at i end its line (a trailing comment after it does not count)? *>
fn bool Fmt.opens_lines(&self, sz i)
{
	Src* s = self.src;
	sz k = i + 1;
	while (k < s.len() && !s.toks[k].code && self.out[k].nl == 0) k++;
	return k < s.len() && self.out[k].nl > 0;
}

fn sz Fmt.indent_width(&self, Indent ind)
{
	sz unit = self.cfg.indent_style == TAB ? self.cfg.tab_width : self.cfg.indent_size;
	return text_width(ind.extra, ind.levels * unit, self.cfg.tab_width);
}

<* Indentation of a line starting with token i inside frame f. *>
fn Indent Fmt.indent_for(&self, sz i, Frame* f)
{
	Src* s = self.src;
	sz j = i;
	if (!s.toks[i].code)
	{
		// an own-line comment is indented like the code that follows it
		j = s.next_code(i);
		if (j == NO) return f.content;
		Tok* n = &s.toks[j];
		bool closes = (n.type == RBRACE || is_ct_end(n.type) || n.type == CT_ELSE) && n.match == f.opener;
		if (closes) return f.content;
		if (is_case_label(n.type) && n.parent != NO)
		{
			if (f.kind == CASE && f.owner == n.parent) return f.base;
			if (f.opener == n.parent) return f.content;
		}
	}
	Tok* t = &s.toks[j];
	sz p = s.prev_code(j);
	TokenType pt = s.type_at(p);
	bool head = t.encl == f.anchor && (p == NO || pt == EOS || pt == RBRACE || s.toks[p].label || p == f.anchor
		|| (pt == COMMA && f.anchor != NO && s.toks[f.anchor].brace != BLOCK) || pt == CT_ELSE || is_ct_end(pt));
	// `case X:` then `{` on its own line: at the case level or one deeper, as in the source
	if (head && f.kind == CASE && t.type == LBRACE && i == j && p != NO && s.toks[p].label)
	{
		sz tw = self.cfg.tab_width;
		bool deeper = text_width(s.indent_of(j), 0, tw) > text_width(f.head_src, 0, tw);
		return deeper ? f.content : f.base;
	}
	if (head)
	{
		// the line starts the statement (possibly after a comment on the line, which may begin
		// lines above: `/* … */ x`); its source indentation is that of the line's first token
		if (self.same_output_line(i, j))
		{
			f.head = f.content;
			f.head_src = s.indent_of(i);
			f.has_head = true;
		}
		return f.content;
	}
	Indent base = f.has_head ? f.head : f.content;
	if (t.type == LBRACE && (t.brace == BLOCK || t.brace == BODY) && i == j) return base;
	self.out[i].cont = true;
	// the members of a multi-line `faultdef` are one level in, like those of an enum body
	if (t.fault_member) return base.deeper();
	switch (self.cfg.continuation)
	{
		case KEEP:
			// relative to the line the statement started on (none: one level, as `indent` does)
			if (!f.has_head) nextcase INDENT;
			String extra = self.relative(s.indent_of(i), f.head_src);
			// inside an initializer that opened on an earlier line and has no lines of its own
			// (`= { { 1, 2 },` then `{ 3, 4 },`): at least one level in, a closer excepted
			if (extra.len == 0 && !(is_closer(t.type) && i == j) && self.in_open_initializer(t.encl)) return base.deeper();
			// (a tab after alignment spaces would stop short: write its width in spaces)
			if (self.cfg.case_continuation == ALIGN && base.extra.contains(" ") && extra.contains("\t")) extra = spaces(text_width(extra, 0, self.cfg.tab_width));
			Indent kept = { base.levels, base.extra.tconcat(extra) };
			// (written as spaces, a tab of the extra is as wide as it is here: a frame opened below this line
			// adds levels in front of it, which would move its tab stops)
			if (self.cfg.indent_style == SPACE && kept.extra.contains("\t")) kept.extra = spaces(self.indent_width(kept) - base.levels * self.cfg.indent_size);
			return kept;
		case ALIGN:
			sz o = t.encl;
			// (under the first token after the opener; not under a comment there, which aligning moves)
			if (o != NO && (s.toks[o].type == LPAREN || s.toks[o].type == LBRACKET) && o + 1 < i && self.out[o + 1].nl == 0
				&& s.toks[o + 1].code)
			{
				Indent line = self.out[self.out[o].line_tok].indent;
				sz pad = self.out[o + 1].col - self.indent_width(line);
				if (pad > 0) return { line.levels, line.extra.tconcat(spaces(pad)) };
			}
			nextcase INDENT;
		case INDENT:
			return is_closer(t.type) && i == j ? base : base.deeper();
	}
}

<* Is o the '{' of an initializer whose first line carries elements, so that no frame was opened for it? *>
fn bool Fmt.in_open_initializer(&self, sz o)
{
	if (o == NO) return false;
	Tok* b = &self.src.toks[o];
	return b.type == LBRACE && b.brace == INIT && !self.opens_lines(o);
}

<* Are tokens i..j on one output line? *>
fn bool Fmt.same_output_line(&self, sz i, sz j)
{
	for (sz k = i + 1; k <= j; k++) if (self.out[k].nl > 0) return false;
	return true;
}

<* The extra indentation of source indent `line` over the head line's source indent `head`. *>
fn String Fmt.relative(&self, String line, String head)
{
	sz tw = self.cfg.tab_width;
	String extra;
	if (line.starts_with(head))
	{
		extra = line[head.len..];
	}
	else
	{
		sz w = text_width(line, 0, tw) - text_width(head, 0, tw);
		if (w <= 0) return "";
		extra = line.contains(" ") ? spaces(w) : tabs(w / tw);
	}
	// a head indented with spaces under tab indentation: the extra spaces become tabs (as wide)
	bool head_spaces = head.len > 0 && !head.contains("\t");
	if (self.cfg.indent_style == TAB && head_spaces && !extra.contains("\t"))
	{
		return tabs(extra.len / tw).tconcat(spaces(extra.len % tw));
	}
	return extra;
}

<* Decide the same-line gap before token i. *>
fn void Fmt.space(&self, sz i)
{
	Src* s = self.src;
	Config* c = self.cfg;
	Out* o = &self.out[i];
	String gap = s.gap(i);
	if (s.is_empty_closer(i) && self.out[i].nl == 0)
	{
		o.spacing = "";     // `{}`
		return;
	}
	if (s.gap_breaks(i))
	{
		// a statement's ';' that was joined to the code before it has no space
		bool semi = s.is_statement_semi(i);
		// (a joined line gets one space, unless the spacing rule says none: `{}(void)` stays tight on the next run)
		bool tight = semi || s.space_rule(i, c) == NONE;
		o.spacing = tight ? "" : " ";     // a line that was joined (brace or else style)
		return;
	}
	Space rule = s.space_rule(i, c);
	bool comment = is_comment_type(s.toks[i].type);
	// c3f_trailing_comment_spaces: a fixed distance to a trailing // comment
	if (s.toks[i].type == LINE_COMMENT && c.trailing_comment_spaces && c.align_comments != ALWAYS)
	{
		o.spacing = spaces(c.trailing_comment_spaces);
		return;
	}
	bool wide = gap.len >= 2 || (gap.len == 1 && gap[0] == '\t');
	if (wide && (comment ? c.align_comments != OFF : c.align != OFF))
	{
		o.anchor = true;
		o.spacing = gap;
		return;
	}
	if (wide && rule == KEEP) rule = ONE;
	o.spacing = self.apply(i, rule, gap);
}

<* The text for a same-line gap; removing a space never merges two tokens (a space can always be added). *>
fn String Fmt.apply(&self, sz i, Space rule, String gap)
{
	Tok* a = self.tok(i - 1);
	Tok* b = self.tok(i);
	switch (rule)
	{
		case KEEP: return gap;
		case NONE: return gap.len == 0 || glue_safe(a.text, b.text, a.type, b.type) ? "" : " ";
		case ONE: return " ";
	}
}

// ---- text helpers --------------------------------------------------------------------------

<* Column after writing `text` from column `col` (tabs expand, UTF-8 counts characters, newlines restart). *>
fn sz text_width(String text, sz col, sz tab_width)
{
	foreach (ch : text)
	{
		switch
		{
			case ch == '\n': col = 0;
			case ch == '\t': col = (col / tab_width + 1) * tab_width;
			case (ch & 0xC0) == 0x80: break;
			default: col++;
		}
	}
	return col;
}

fn String spaces(sz n) => repeat(' ', n);
fn String tabs(sz n) => repeat('\t', n);

fn String repeat(char c, sz n)
{
	if (n <= 0) return "";
	DString d;
	d.tinit();
	d.append_char_repeat(c, n);
	return d.str_view();
}
