module c3f;
import c3::lexer;

enum Space : char { KEEP, NONE, ONE }

<* One cell of the generated spacing table: how often the stdlib wrote no space / one space. *>
struct Rule
{
	char      level;      // 4: (p2, p1, next, bracket, before bracket)  3: (p2, p1, next)  2: (p1, next)
	TokenType p2, p1, nx, co, cb;
	bool      ty;         // the token before the gap ends a type (`]`, `>]`, `}` of generic arguments, `*` of a pointer type)
	BraceKind bk;         // the brace the gap is inside (NONE: none)
	uint      n0, n1;
}

<* Context of the gap before token i. *>
struct GapKey { TokenType p2, p1, nx, co, cb; bool ty; BraceKind bk; }

<* A lone `_` is spaced like any other name (the stdlib has too few of them to learn it). *>
fn TokenType name_of(TokenType t) @inline => t == UNDERSCORE ? IDENT : t;

fn GapKey Src.gap_key(&self, sz i)
{
	sz o = self.toks[i].encl;
	return {
		.p2 = i >= 2 ? name_of(self.toks[i - 2].type) : INVALID,
		.p1 = name_of(self.toks[i - 1].type),
		.nx = name_of(self.toks[i].type),
		.co = o == NO ? TokenType.INVALID : self.toks[o].type,
		.cb = o == NO || o == 0 ? TokenType.INVALID : name_of(self.toks[o - 1].type),
		.ty = i >= 1 && self.ends_type_before(i - 1),
		.bk = self.gap_brace(i),
	};
}

<* The brace kind of the gap before token i: the '{' before it, or the '}' after it (NONE: neither). *>
fn BraceKind Src.gap_brace(&self, sz i)
{
	if (i >= 1 && self.toks[i - 1].type == LBRACE) return self.toks[i - 1].brace;
	if (self.toks[i].type == RBRACE && self.toks[i].match != NO) return self.toks[self.toks[i].match].brace;
	return NONE;
}

<* Does token j end a type: a closing `]`, `>]` or `}` of a type, or the `*` of a pointer type? (A value's `]` is not.) *>
fn bool Src.ends_type_before(&self, sz j)
{
	switch (self.toks[j].type)
	{
		case RBRACKET: case RVEC: case RBRACE: return self.closes_type(j);
		case STAR: return self.is_type_star(j);
		default: return false;
	}
}

fn ulong pack(char level, TokenType p2, TokenType p1, TokenType nx, TokenType co, TokenType cb, bool ty, BraceKind bk)
{
	return (ulong)level << 40 | (ulong)p2.ordinal << 32 | (ulong)p1.ordinal << 24
		| (ulong)nx.ordinal << 16 | (ulong)co.ordinal << 8 | (ulong)cb.ordinal | (ty ? 1UL << 48 : 0) | (ulong)bk.ordinal << 49;
}

<* The table cell of this context at a level: the fields the level does not look at are left out. *>
fn Rule GapKey.cell(&self, char level)
{
	return {
		.level = level,
		.p2 = level >= 3 ? self.p2 : TokenType.INVALID,
		.p1 = self.p1,
		.nx = self.nx,
		.co = level == 4 ? self.co : TokenType.INVALID,
		.cb = level == 4 ? self.cb : TokenType.INVALID,
		.ty = self.ty,
		.bk = self.bk,
	};
}

fn ulong GapKey.pack(&self, char level) => self.cell(level).pack();

fn GapKey Rule.key(&self) => { self.p2, self.p1, self.nx, self.co, self.cb, self.ty, self.bk };

fn ulong Rule.pack(&self) => pack(self.level, self.p2, self.p1, self.nx, self.co, self.cb, self.ty, self.bk);

// The table as open addressing over a fixed array: built once, never allocated.
const sz SLOTS = 8192;
Rule*[SLOTS] slots @local;
bool slots_ready @local;

fn sz slot_of(ulong key) @local => (sz)((key * 0x9E3779B97F4A7C15) >> 51);

<*
 The cell that decides a context: the most specific one. In strict mode, the most specific one
 that is consistent (an inconsistent context falls back to a broader one); if none is consistent,
 the broadest inconsistent one.
*>
fn Rule*? find_rule(GapKey* key, bool strict) @local
{
	$assert SPACING_RULES.len * 2 <= SLOTS : "spacing table too large: raise SLOTS";
	if (!slots_ready)
	{
		foreach (&r : SPACING_RULES)
		{
			sz k = slot_of(r.pack());
			while (slots[k]) k = (k + 1) & (SLOTS - 1);
			slots[k] = r;
		}
		slots_ready = true;
	}
	Rule* found;
	for (char level = 4; level >= 2; level--)
	{
		ulong want = key.pack(level);
		for (sz k = slot_of(want); slots[k]; k = (k + 1) & (SLOTS - 1))
		{
			if (slots[k].pack() != want) continue;
			if (!strict || slots[k].consistent()) return slots[k];
			found = slots[k];
			break;
		}
	}
	return found ?: NOT_FOUND~;
}

const float THRESHOLD = 0.99;

const uint MIN_COUNTER_EXAMPLES = 3;   // fewer than this against the majority is not a style

fn uint Rule.majority_count(&self) @inline => max(self.n0, self.n1);
fn bool Rule.consistent(&self) @inline => (float)self.majority_count() >= THRESHOLD * (float)(self.n0 + self.n1);

<* A cell that is neither consistent nor clearly inconsistent says nothing; its coarser cell decides. *>
fn bool Rule.weak(&self) => !self.consistent() && self.n0 + self.n1 - self.majority_count() < MIN_COUNTER_EXAMPLES;

<* The table's answer; strict mode takes the majority even where the stdlib is inconsistent. *>
fn Space Rule.decide(&self, bool strict)
{
	if (self.consistent() || (strict && self.n0 != self.n1)) return self.n1 > self.n0 ? Space.ONE : Space.NONE;
	return KEEP;   // inconsistent, or a tie even for strict
}

fn Space Src.table_space(&self, sz i, bool strict)
{
	GapKey key = self.gap_key(i);
	if (try r = find_rule(&key, strict)) return r.decide(strict);
	return KEEP;
}

fn bool is_operand_start(TokenType t)
{
	switch (t)
	{
		case IDENT: case UNDERSCORE: case CONST_IDENT: case INTEGER: case REAL: case STRING: case CHAR_LITERAL: case BYTES:
		case TYPE_IDENT: case CT_TYPE_IDENT:
		case LPAREN: case AT_IDENT: case HASH_IDENT: case CT_IDENT: case NULL: case TRUE: case FALSE:
		case AMP: case AND: case STAR: case BANG: case BIT_NOT: case MINUS: case BUILTIN: case CT_VAARG:
		case CT_TYPEOF: case CT_REFLECT: case CT_EVAL: case PLUSPLUS: case MINUSMINUS:
			return true;
		default:
			return false;
	}
}

<* Is the ')' at r the end of a cast `(Type)`? (Cached: chains like `(A)(B)(C)x` stay linear.) *>
fn bool Src.is_cast_close(&self, sz r)
{
	if (self.memo[r] & 3) return (self.memo[r] & 3) == 2;
	bool v = self.cast_close_uncached(r);
	self.memo[r] |= v ? 2 : 1;
	return v;
}

fn void Src.init_memo(&self)
{
	self.memo.tinit(self.len());
	for (sz k = 0; k < self.len(); k++) self.memo.push(0);
}

fn bool Src.cast_close_uncached(&self, sz r)
{
	Tok* t = &self.toks[r];
	if (t.type != RPAREN || t.match == NO || r + 1 >= self.len()) return false;
	if (!is_operand_start(self.toks[r + 1].type)) return false;
	sz q = t.match;
	sz bi = self.prev_code(q);
	TokenType before = self.type_at(bi);
	if (before == RPAREN && self.toks[bi].match != NO && self.is_cast_close(bi)) before = INVALID;   // (A)(B)x
	if (before == RPAREN && self.is_header_close(bi)) before = INVALID;   // `if (x) (void)f();`
	switch (before)
	{
		case IDENT: case UNDERSCORE: case AT_IDENT: case CONST_IDENT: case RPAREN: case RBRACKET: case RBRACE: case IF:
		case WHILE: case FOR: case FOREACH: case FOREACH_R: case SWITCH: case HASH_IDENT: case CT_IDENT:
		case CATCH: case TRY: case FUNC: case MACRO: case CT_TYPEOF: case CT_REFLECT: case CT_DEFINED:
		case CT_EVAL: case CT_FEAT: case CT_TYPEFROM: case CT_STRINGIFY: case CT_ASSERT: case CT_ERROR:
		case CT_ECHO: case CT_EMBED: case CT_INCLUDE: case CT_EXEC: case CT_EXPAND: case CT_VAARG:
		case BUILTIN: case LENGTHOF: case ASSERT:
			return false;
		default:
			if (is_type_token(before)) return false;
	}
	if (q + 1 >= r) return false;
	TokenType first = self.toks[q + 1].type;
	if (!is_type_token(first) && !(first == IDENT && self.type_at(q + 2) == SCOPE)) return false;
	switch (self.toks[r - 1].type)
	{
		case STAR: case RBRACKET: case RVEC: case RBRACE: case QUESTION: break;
		default: if (!is_type_token(self.toks[r - 1].type)) return false;
	}
	for (sz k = q + 1; k < r; k++)
	{
		switch (self.toks[k].type)
		{
			case STAR: case LBRACKET: case RBRACKET: case INTEGER: case LVEC: case RVEC: case QUESTION:
			case SCOPE: case IDENT: case LBRACE: case RBRACE: case COMMA: case CONST_IDENT:
				break;
			default:
				if (!is_type_token(self.toks[k].type)) return false;
		}
	}
	return true;
}

fn bool is_control(TokenType t) => t == IF || t == WHILE || t == FOR || t == FOREACH || t == FOREACH_R || t == SWITCH;

<* Is the ':' at i the one of a `foreach (i, v : list)` header? *>
fn bool Src.is_foreach_colon(&self, sz i)
{
	Tok* t = &self.toks[i];
	if (t.type != COLON || t.label || t.encl == NO || self.toks[t.encl].type != LPAREN) return false;
	TokenType k = self.type_at(self.prev_code(t.encl));
	return k == FOREACH || k == FOREACH_R;
}

<* Is the ')' at r the end of a call's arguments, `f(…)`, `a[i](…)`, `f(x)(…)`? *>
fn bool Src.closes_call(&self, sz r)
{
	Tok* t = &self.toks[r];
	if (t.type != RPAREN || t.match == NO) return false;
	switch (self.type_at(self.prev_code(t.match)))
	{
		case IDENT: case UNDERSCORE: case AT_IDENT: case CONST_IDENT: case HASH_IDENT: case CT_IDENT: case RPAREN: case RBRACKET: case BUILTIN:
			return true;
		default:
			return false;
	}
}

<* Can a variadic `...` follow this token as `Type... name` (the types the learned table has no cells for)? *>
fn bool ends_type(TokenType t) => is_base_type(t) || t == STAR || t == QUESTION;

<*
 Is the '(' at i the parameter list of a function type, `fn int?(int x)` or `fn int*(int x)`? A type
 suffix (`?`, `*`, `[]`) may follow the base type or name; the name is not needed, so the list is
 tight with or without one (`fn int? f(int x)` also has its '(' after a name, which is not a type).
*>
fn bool Src.is_fn_type_params(&self, sz i)
{
	if (i < 2 || self.toks[i].type != LPAREN) return false;
	sz k = i - 1;
	while (k > 0 && (self.toks[k].type == QUESTION || self.toks[k].type == STAR || self.toks[k].type == RBRACKET))
	{
		k = self.toks[k].type == RBRACKET && self.toks[k].match != NO ? self.toks[k].match - 1 : k - 1;
	}
	if (k == 0 || !is_type_token(self.toks[k].type)) return false;
	return self.toks[k - 1].type == FUNC;
}

<* Is token i the '}' right after its '{' (`{}`)? *>
fn bool Src.is_empty_closer(&self, sz i) @inline => self.toks[i].type == RBRACE && self.toks[i].match == i - 1;

<* A ';' that ends a statement: not one inside parentheses (a `for` header). Top level counts. *>
fn bool Src.is_statement_semi(&self, sz i) @inline => self.toks[i].type == EOS && (self.toks[i].encl == NO || self.toks[self.toks[i].encl].type != LPAREN);

<* Is the '(' at i the list of a declaration like `struct Foo (Bar)`: after its name, before any '=' or body? *>
fn bool Src.is_type_header_paren(&self, sz i)
{
	sz start = self.stmt_start(i);
	switch (self.toks[start].type)
	{
		case STRUCT: case UNION: case TYPEDEF: case ENUM: break;
		default: return false;
	}
	for (sz k = start + 1; k < i; k++)
	{
		TokenType t = self.toks[k].type;
		if (t == EQ || t == FUNC || t == LBRACE) return false;
	}
	return true;
}

<* Is the ')' at r the end of the header of `if`, `while`, `for`, `foreach`, `foreach_r` or `switch`? *>
fn bool Src.is_header_close(&self, sz r)
{
	Tok* t = &self.toks[r];
	if (t.type != RPAREN || t.match == NO) return false;
	return is_control(self.type_at(self.prev_code(t.match)));
}

<* Is the ':' at i the separator of a slice `s[a:b]`? *>
fn bool Src.is_slice_colon(&self, sz i)
{
	Tok* t = &self.toks[i];
	return t.type == COLON && !t.label && t.encl != NO && self.toks[t.encl].type == LBRACKET && !t.ternary;
}

<* Is the '*' at s part of a pointer type (`Foo* p`, `(int*)x`)? (Cached, like is_cast_close.) *>
fn bool Src.is_type_star(&self, sz s)
{
	if (s >= self.len()) return false;
	if (self.memo[s] & 12) return (self.memo[s] & 12) == 8;
	bool v = self.type_star_uncached(s);
	self.memo[s] |= v ? 8 : 4;
	return v;
}

<* Does the ']', '>]' or '}' at r end a type (`int[2]`, `Foo{int}`, `List{int}[2]`, `int*[4]`)? *>
fn bool Src.closes_type(&self, sz r)
{
	Tok* t = &self.toks[r];
	if (t.match == NO) return false;
	sz b = self.prev_code(t.match);
	if (b == NO) return false;
	switch (self.toks[b].type)
	{
		case RBRACKET: case RVEC: case RBRACE: return self.closes_type(b);
		case STAR: return self.is_type_star(b);
		default: return is_type_token(self.toks[b].type);
	}
}

fn bool Src.type_star_uncached(&self, sz s)
{
	if (s == 0 || s + 1 >= self.len() || self.toks[s].type != STAR) return false;
	Tok* p = &self.toks[s - 1];
	bool typed;
	switch (p.type)
	{
		case STAR: typed = self.is_type_star(s - 1);
		case RBRACKET: case RVEC: case RBRACE: typed = self.closes_type(s - 1);
		default: typed = is_type_token(p.type);
	}
	if (!typed) return false;
	switch (self.toks[s + 1].type)
	{
		case IDENT: case UNDERSCORE: case CT_IDENT: case HASH_IDENT: case RPAREN: case COMMA: case STAR: case EOS: case RBRACKET:
		case LBRACKET: case CT_TYPE_IDENT: case TYPE_IDENT:   // `Foo* Bar.method()`
			return true;
		default:
			return false;
	}
}

<* Is the token written with operator characters only (`+=`, `->`, `?`, `::`)? *>
fn bool is_operator(Tok* t)
{
	switch (t.type)
	{
		case AMP: case BIT_OR: case BIT_XOR: case BIT_NOT: case BANG: case PLUS: case MINUS: case STAR: case DIV: case MOD:
		case QUESTION: case QUESTQUEST: case ELVIS: case BANGBANG: case SHR_OP: case SHL_OP: case PLUSPLUS: case MINUSMINUS:
		case CT_CONCAT_OP: case CT_TERNARY:
		case EQ: case SHR_ASSIGN: case SHL_ASSIGN: case PLUS_ASSIGN: case MINUS_ASSIGN: case MULT_ASSIGN: case DIV_ASSIGN:
		case MOD_ASSIGN: case BIT_AND_ASSIGN: case BIT_XOR_ASSIGN: case BIT_OR_ASSIGN: case CT_CONCAT_ASSIGN:
		case LESS: case GREATER: case AND: case OR: case LESS_EQ: case GREATER_EQ: case EQEQ: case NOT_EQUAL: case CT_AND_OP:
		case CT_OR_OP:
		case COLON: case SCOPE: case DOT: case DOTDOT: case ELLIPSIS: case ARROW: case IMPLIES:
			return true;
		// `//`, `/**/`, `<**>` and what the lexer does not know can be made of the same characters
		case INVALID: case CONTRACT: case LINE_COMMENT: case BLOCK_COMMENT:
			foreach (c : t.text) if (!is_op_char(c)) return false;
			return t.text.len > 0;
		default:
			return false;
	}
}

fn bool Src.same_line(&self, sz i) @inline => i > 0 && i < self.len() && self.toks[i].nl == 0;

<* Is the ':' at c the colon of a `case` or `default` label? The label starts after the last statement boundary before it. *>
fn bool Src.is_case_colon(&self, sz c)
{
	if (self.toks[c].type != COLON) return false;
	sz k = c;
	while (k > 0)
	{
		TokenType p = self.toks[k - 1].type;
		if (p == EOS || p == LBRACE || p == RBRACE || p == COLON) break;
		k--;
	}
	TokenType first = self.toks[k].type;
	return first == CASE || first == DEFAULT || first == CT_CASE || first == CT_DEFAULT;
}

<*
 Is the gap before token i inside a binary operator followed by a prefix operator (`a + *q`, `a - -b`),
 either before the binary operator or before the prefix one? `**` is left out: `a**b` stays tight.
*>
fn bool Src.binary_then_prefix(&self, sz i)
{
	if (i == 0 || i + 1 >= self.len()) return false;
	// (a pair of stars is `**`, or `a * *b`, which the rules above and the table settle)
	if (self.toks[i - 1].type == STAR && self.toks[i].type == STAR) return false;
	if (self.toks[i].type == STAR && self.toks[i + 1].type == STAR) return false;
	if (self.same_line(i) && self.is_binary(i - 1) && self.is_unary(i)) return true;
	return self.same_line(i) && self.same_line(i + 1) && self.is_binary(i) && self.is_unary(i + 1);
}

<*
 Space for the same-line gap before token i, before the guards. Both sides of an operator
 follow the source if either side does, so `a*b` and `a *b` never become lopsided.
*>
fn Space Src.space_rule(&self, sz i, Config* cfg)
{
	if (self.is_unary(i - 1)) return NONE;
	// a statement's ';' is written after the code before it, in every style (not a `for` header's)
	if (self.is_statement_semi(i)) return NONE;
	// `a ** b` is `a * *b`: the binary `*` is spaced on both sides, as written (`a**b` stays tight)
	if (self.toks[i].type == STAR && self.toks[i - 1].type == STAR && self.same_line(i) && self.is_binary(i - 1) && self.is_unary(i)
		&& (self.gap(i - 1).len > 0 || self.gap(i).len > 0)) return ONE;
	// the compile-time operators `&&&`, `|||` and `+++` are always binary: spaced on both sides, in every style
	if (is_ct_binary_op(self.toks[i].type) || is_ct_binary_op(self.toks[i - 1].type)) return ONE;
	// a binary operator that starts a line (a wrapped `a\n* b`): the table would read it as `*p`
	if (self.toks[i - 1].nl > 0 && self.is_binary(i - 1)) return ONE;
	// strict: a binary operator and the prefix operator after it are spaced on both sides: `a + *q`
	if (cfg.spacing == STRICT && self.binary_then_prefix(i)) return ONE;
	Space rule = self.gap_rule(i, cfg);
	// the inside of a one-line `{ … }` is padded alike on both ends
	sz open = self.toks[i - 1].type == LBRACE ? i - 1 : self.toks[i].type == RBRACE ? self.toks[i].match : NO;
	// (both inner gaps on the line: a `{ … }` that was wrapped keeps the padding it had on one line)
	if (open != NO && self.toks[open].match > open + 1
		&& self.toks[open + 1].nl == 0 && self.toks[self.toks[open].match].nl == 0)
	{
		sz close = self.toks[open].match;
		Space a = self.gap_rule(open + 1, cfg);
		Space b = self.gap_rule(close, cfg);
		// the sides disagree, or one follows the source: a symmetric source stays, a lopsided one gets
		// spaces (generic arguments: none, `List{int}`)
		Space lopsided = self.toks[open].brace == GENERIC ? Space.NONE : Space.ONE;
		if (a == KEEP || b == KEEP || a != b) return (self.gap(open + 1).len > 0) == (self.gap(close).len > 0) ? Space.KEEP : lopsided;
	}
	if (rule == KEEP) return KEEP;
	// the other side of the operator next to this gap: when it disagrees, the operator is looked at as a whole
	Space side;
	if (is_operator(&self.toks[i]) && self.same_line(i + 1) && self.lopsided_operator(i, true, rule, cfg, &side)) return side;
	if (is_operator(&self.toks[i - 1]) && self.same_line(i - 1) && self.lopsided_operator(i - 1, false, rule, cfg, &side)) return side;
	return rule;
}

<*
 The gap on one side of operator o (after it when `after`, before it otherwise) is decided by `rule`; the other side
 disagrees. A symmetric source stays, a lopsided one gets spaces. Returns true, with the space in `out`, when the
 other side settles it. A prefix operator (`f(x) * -1`) is spaced by what comes before it alone.
*>
fn bool Src.lopsided_operator(&self, sz o, bool after, Space rule, Config* cfg, Space* out)
{
	Space other = self.gap_rule(after ? o + 1 : o, cfg);
	if (after)
	{
		if (other == rule || self.is_unary(o)) return false;
		if (other == KEEP)
		{
			*out = KEEP;
			return true;
		}
	}
	else
	{
		if (other == KEEP)
		{
			*out = KEEP;
			return true;
		}
		if (other == rule) return false;
	}
	if (!self.is_binary(o)) return false;
	*out = self.symmetric(o);
	return true;
}

<* The table disagrees about the two sides of binary operator o: a symmetric source stays, a lopsided one gets spaces. *>
fn Space Src.symmetric(&self, sz o)
{
	bool before = self.gap(o).len > 0;
	bool after = self.gap(o + 1).len > 0;
	return before == after ? Space.KEEP : Space.ONE;
}

<* Is token o a prefix operator (`-x`, `*p`, `&v`, `&&temp`, `!b`, `~m`) right before its operand? *>
fn bool Src.is_unary(&self, sz o)
{
	if (o >= self.len() - 1) return false;
	switch (self.toks[o].type)
	{
		case MINUS: case STAR: case AMP: case AND: case BANG: case BIT_NOT: case PLUS:
			break;
		default:
			return false;
	}
	if (!self.same_line(o + 1) || !is_operand_start(self.toks[o + 1].type)) return false;
	// what comes before, comments skipped
	sz pi = self.prev_code(o);
	if (pi == NO) return true;
	Tok* p = &self.toks[pi];
	switch (p.type)
	{
		case LPAREN: case LBRACKET: case LBRACE: case LVEC: case COMMA: case EOS: case COLON: case IMPLIES:
		case RETURN: case CASE: case ASSERT:
		case CT_ELSE: case CT_ENDIF: case CT_ENDFOR: case CT_ENDFOREACH: case CT_ENDSWITCH:   // `$endif *p = 1;`
			return true;
		case RBRACE:
			// a statement after a block: `} *p = 1;`
			return p.match != NO && (self.toks[p.match].brace == BLOCK || self.toks[p.match].brace == BODY);
		case RPAREN:
			// after a cast, or at the start of the statement of `if (…)`, `foreach (…)`, …
			return self.is_cast_close(pi) || self.is_header_close(pi);
		case BANG: case BANGBANG: case BIT_NOT: case PLUSPLUS: case MINUSMINUS:
			// postfix after an operand (`foo()! + 1`, `i++ - 1`): then o is binary
			sz before = self.prev_code(pi);
			return before == NO || !is_operand_end(self.toks[before].type);
		case STAR:
			// after a binary `*` (`a * -b`) or a prefix one (`*-p`), not after a pointer type
			return self.is_binary(pi) || (!self.is_type_star(pi) && self.is_unary(pi));
		default:
			return is_operator(p);
	}
}

fn bool is_operand_end(TokenType t)
{
	switch (t)
	{
		case IDENT: case CONST_IDENT: case INTEGER: case REAL: case STRING: case CHAR_LITERAL: case BYTES:
		case RPAREN: case RBRACKET: case TRUE: case FALSE: case NULL: case CT_IDENT: case HASH_IDENT:
			return true;
		default:
			return false;
	}
}

fn bool is_ct_binary_op(TokenType t) => t == CT_AND_OP || t == CT_OR_OP || t == CT_CONCAT_OP || t == CT_CONCAT_ASSIGN;

fn bool is_binary_op(TokenType t)
{
	switch (t)
	{
		case STAR: case DIV: case MOD: case PLUS: case MINUS: case AMP: case BIT_OR: case BIT_XOR: case SHL_OP:
		case SHR_OP: case EQEQ: case NOT_EQUAL: case LESS_EQ: case GREATER_EQ: case LESS: case GREATER:
		case AND: case OR: case QUESTQUEST: case ELVIS: case EQ: case PLUS_ASSIGN: case MINUS_ASSIGN: case DOTDOT:
		case MULT_ASSIGN: case DIV_ASSIGN: case MOD_ASSIGN: case SHL_ASSIGN: case SHR_ASSIGN:
		case BIT_AND_ASSIGN: case BIT_OR_ASSIGN: case BIT_XOR_ASSIGN: case CT_AND_OP: case CT_OR_OP: case CT_CONCAT_OP:
			return true;
		default:
			return false;
	}
}

<* Is token o an infix operator between two operands (not a cast, not a pointer type)? *>
fn bool Src.is_binary(&self, sz o)
{
	if (o == 0 || o + 1 >= self.len() || !is_binary_op(self.toks[o].type)) return false;
	TokenType p = self.toks[o - 1].type;
	if (!is_operand_end(p) || !is_operand_start(self.toks[o + 1].type)) return false;
	if (p == RPAREN && self.is_cast_close(o - 1)) return false;
	// `if (x) *p = 1;`: what follows a control header starts a statement
	if (p == RPAREN && self.is_header_close(o - 1)) return false;
	// `module m <SIZE>;`, `struct Foo <Type>`, `fn void f() <Type>`: generic parameters of a declaration
	if ((self.toks[o].type == LESS || self.toks[o].type == GREATER) && self.toks[o].encl == NO)
	{
		switch (self.type_at(self.stmt_start(o)))
		{
			case MODULE: case STRUCT: case UNION: case BITSTRUCT: case ALIAS: case INTERFACE: case ENUM: case TYPEDEF:
				return false;
			case FUNC: case MACRO:
				if (!self.after_implies(o)) return false;
			default:
		}
	}
	return !self.is_type_star(o);
}

fn Space Src.gap_rule(&self, sz i, Config* cfg)
{
	Tok* prev = &self.toks[i - 1];
	Tok* next = &self.toks[i];
	// `a ? b : c`: the '?' and ':' have a space on both sides (`???` is left to the table)
	if ((next.ternary && next.type != CT_TERNARY) || (prev.ternary && prev.type != CT_TERNARY)) return ONE;
	// `Type... name`: the ellipsis hugs the type (the stdlib: always, as in `args...`), the name follows after a space
	if (next.type == ELLIPSIS && ends_type(prev.type)) return NONE;
	if (prev.type == ELLIPSIS && i >= 2 && ends_type(self.toks[i - 2].type) && (next.type == IDENT || next.type == CT_IDENT || next.type == HASH_IDENT)) return ONE;
	// the list after the name of a type declaration is spaced off it: `struct Foo (Bar)`, `enum E : int (String name)` (the stdlib: 98%)
	if (next.type == LPAREN && next.encl == NO && (prev.type == TYPE_IDENT || is_base_type(prev.type)) && self.is_type_header_paren(i)) return ONE;
	// strict: the parameter list of a function type is tight, `fn int?(int x)` as `fn void(int x)`
	if (cfg.spacing == STRICT && next.type == LPAREN && self.is_fn_type_params(i)) return NONE;
	// the gap inside a pair of braces: generic arguments, blocks and initializers (see inside_brace_space)
	Space inside;
	if (self.inside_brace_space(i, cfg, &inside)) return inside;
	// strict: a compound literal hugs its type, `(Foo){ … }` (the stdlib: 40 to 7)
	if (cfg.spacing == STRICT && next.type == LBRACE && next.brace == INIT && prev.type == RPAREN) return NONE;
	// a block or body is spaced off what it belongs to: `fn void f() {`, `enum E {`, `else {`
	if (next.type == LBRACE && (next.brace == BLOCK || next.brace == BODY)) return ONE;
	// a binary operator after a call is spaced, `f(x) * y` (the table also counts `(Foo)*p`)
	if ((self.closes_call(i - 1) && self.is_binary(i)) || (i >= 2 && self.closes_call(i - 2) && self.is_binary(i - 1))) return ONE;
	// control headers are spaced as the stdlib writes them (99%): `if (x)`, `foreach (i, v : list)`
	if (next.type == LPAREN && is_control(prev.type)) return ONE;
	if ((next.type == COLON && self.is_foreach_colon(i)) || (prev.type == COLON && self.is_foreach_colon(i - 1))) return ONE;
	// the ':' of a label or compile-time header is tight: `case X:`, `$if cond:`
	if (next.type == COLON && next.label) return NONE;
	// the statement after the ':' of a case or default label is spaced off it: `case 0: defer 0;` (the stdlib writes the space almost always)
	if (prev.type == COLON && self.is_case_colon(i - 1) && self.same_line(i)) return ONE;
	// `$assert cond : "message"`
	if (next.message || prev.message) return ONE;
	// `if (x) y;`: the statement after a control header is spaced off
	if (prev.type == RPAREN && self.is_header_close(i - 1) && next.type != EOS && next.type != LBRACE) return ONE;
	// `s[a:b]`: in strict mode a slice's ':' sits tight (the stdlib writes both `[a:b]` and `[a : b]`)
	if (cfg.spacing == STRICT && ((next.type == COLON && self.is_slice_colon(i)) || (prev.type == COLON && self.is_slice_colon(i - 1)))) return NONE;
	if (prev.type == RPAREN && self.is_cast_close(i - 1)) return cfg.space_after_cast ? Space.ONE : Space.NONE;
	// `int[<*>]?x`, `int[]?x`: the '?' of a nullable array or vector type is tight after its closer
	if (next.type == QUESTION && (prev.type == RBRACKET || prev.type == RVEC) && self.closes_type(i - 1) && !next.ternary) return NONE;
	// `int[2]*? p`: a nullable pointer type is tight after a suffix too, as `Foo*? p`
	if (next.type == STAR && i + 1 < self.len() && self.toks[i + 1].type == QUESTION
		&& (prev.type == RBRACKET || prev.type == RVEC || prev.type == RBRACE) && self.closes_type(i - 1)) return NONE;
	if (cfg.pointer_style == KEEP)
	{
		if ((next.type == STAR && self.is_type_star(i)) || (prev.type == STAR && self.is_type_star(i - 1))) return KEEP;
	}
	else
	{
		bool ident_after = next.type == IDENT || next.type == CT_IDENT || next.type == HASH_IDENT || next.type == TYPE_IDENT;
		if (next.type == STAR && self.is_type_star(i))
		{
			if (prev.type == STAR) return NONE;
			return cfg.pointer_style == TYPE ? Space.NONE : Space.ONE;
		}
		if (prev.type == STAR && self.is_type_star(i - 1) && next.type != STAR)
		{
			return cfg.pointer_style == TYPE && ident_after ? Space.ONE : Space.NONE;
		}
	}
	if (cfg.space_inside_brackets != KEEP)
	{
		Space pad = cfg.space_inside_brackets == TRUE ? Space.ONE : Space.NONE;
		if (prev.type == LBRACKET && next.type != RBRACKET) return pad;
		if (next.type == RBRACKET && prev.type != LBRACKET) return pad;
	}
	return self.table_space(i, cfg.spacing == STRICT);
}

<*
 The gap inside a pair of braces, when a rule decides it (returns true and the space in `out`):
 - generic arguments are tight in strict, `List{Table[3]}` (the stdlib also writes `HashMap { K, V }`);
 - a one-line block or body is spaced inside in strict, as the stdlib writes `{ return x; }`;
 - an initializer list is padded inside in strict, `{ 1, 2 }` (the stdlib: 92 to 98%; the table splits it by what
   follows the brace, which leaves `{{ 1 }, { 2 }}` and `{&x}` lopsided), and c3f_space_inside_braces decides it in every style.
 An empty pair `{}` has no inside.
*>
fn bool Src.inside_brace_space(&self, sz i, Config* cfg, Space* out)
{
	if (i == 0 || i >= self.len()) return false;
	Tok* prev = &self.toks[i - 1];
	Tok* next = &self.toks[i];
	bool after_open = prev.type == LBRACE && prev.match != i;
	bool before_close = next.type == RBRACE && next.match != NO && prev.type != LBRACE;
	if (!after_open && !before_close) return false;
	BraceKind k = after_open ? prev.brace : self.toks[next.match].brace;
	bool strict = cfg.spacing == STRICT;
	switch (k)
	{
		case GENERIC:
			if (!strict) return false;
			*out = NONE;
			return true;
		case BLOCK: case BODY:
			if (!strict) return false;
			*out = ONE;
			return true;
		case INIT:
			if (cfg.space_inside_braces != KEEP)
			{
				*out = cfg.space_inside_braces == TRUE ? ONE : NONE;
				return true;
			}
			if (!strict) return false;
			*out = ONE;
			return true;
		default:
			return false;
	}
}

<* Removing the space between a and b keeps them two tokens of the same kind. *>
fn bool glue_safe(String a, String b, TokenType ta, TokenType tb)
{
	@pool()
	{
		String joined = a.tconcat(b);
		Lexer lx;
		lx.init(joined);
		Token? t1 = lx.next();
		Token? t2 = lx.next();
		if (catch t1) return false;
		if (catch t2) return false;
		if (t1.type != ta || t2.type != tb || t1.text != a || t2.text != b) return false;
		if (try t3 = lx.next()) return t3.type == EOF;
		return true;
	};
}

fn bool is_op_char(char c) => @ok("+-*/%&|^~!<>=?:.".index_of_char(c));
