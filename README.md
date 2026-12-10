# c3f

A fast, token-based formatter for [C3](https://c3-lang.org).

- **Token-based.** It works on tokens, not a grammar, so half-typed code and new syntax do not stop it.

- **Stable.** Formatting twice gives the same bytes: no flapping in CI, no fights with format-on-save.

- **Stdlib style.** Spacing rules learned from the C3 standard library itself; `strict` (the default) writes the more common form where the stdlib varies.

- **Optimal wrapping.** Line breaks are determined by a dynamic programming algorithm ([Yelland](https://github.com/google/rfmt/blob/master/inst/doc/A%20New%20Approach%20to%20Optimal%20Code%20Formatting.pdf), as in Google's rfmt). Opt-in.

Format on save, `.editorconfig`, presets, import sorting and a git hook are included.

With `max_line_length = 72` and `c3f_line_breaks = wrap`,

```c3
fn void main(){
  int[] primes={2,3,5,7,11};
  foreach(i,p:primes){
      if(p>5&&i%2==0)io::printfn("prime %d at %d",p,i);
      total+=compute_weight(p,i,primes.len)*scale_factor_for(category,p);
  }
}
```

becomes

```c3
fn void main()
{
	int[] primes = { 2, 3, 5, 7, 11 };
	foreach (i, p : primes)
	{
		if (p > 5 && i % 2 == 0) io::printfn("prime %d at %d", p, i);
		total += compute_weight(p, i, primes.len)
			* scale_factor_for(category, p);
	}
}
```

## How it compares

The standard library of the c3c 0.8.6 release (366 files, checked with its 1,949 unit tests). Each
formatter runs with its defaults except for the line limit: c3f once more wrapping at 150 columns,
c3fmt with `max_line_length: 150`, c3ls at its default of 150.
c3f c6a00a7, [c3fmt](https://github.com/lmichaudel/c3fmt) v0.3.6 (513a6e5) and
[c3ls](https://github.com/c3lang/c3ls) 1.4.15 (e4e43df), all built with c3c 0.8.7 at `-O3`.
8 cores (AMD EPYC 9355P).

| | c3f | c3f, 150 columns | c3fmt | c3ls |
|---|---|---|---|---|
| Time (median of 5 runs) | 0.16 s ¹ | 0.19 s ¹ | 2.94 s ² ³ | 0.19 s ³ |
| Peak memory | 10 MB | 16 MB | 38 MB | 14 MB |
| Lines changed | 2,975 | 3,478 | 13,089 | 13,860 |
| Lines over 150 columns left (548 before) | 547 | 38 ⁴ | 285 | 12 |
| Files whose code changed ⁵ | 0 | 0 | 9 | 7 |
| Files that change again on a second run | 0 | 0 | 7 | 0 |
| ... and still on a third run | 0 | 0 | 4 | 0 |
| c3c's unit tests (1,949) still pass afterwards | yes | yes | yes | yes |
| Formats a file with a syntax error (e.g. while typing) | yes | yes | no ⁶ | no ⁶ |
| Configurable options | 36 | 36 | 13 | 14 |

¹ Without `--verify`; with it: 0.18 s / 0.22 s.<br>
² The same when pinned to one core.<br>
³ Exit status 1: a valid file is reported as a syntax error and left as written (c3fmt:
`libc/libc.c3`, c3ls: `io/formatter_private.c3`).<br>
⁴ 21 are contract text, 12 one-line structs and blocks, 5 have a long comment or string.<br>
⁵ Differences that remain after removing all whitespace.<br>
⁶ An unclosed `(` in an `if`: c3fmt and c3ls leave the file as it is (exit status 1; from stdin,
no output, and c3fmt crashes). c3f formats it and keeps the damaged part as written up to the next
top-level declaration.

To run the comparison yourself:
`tools/bench.py --c3fmt <path to c3fmt> --c3ls <path to c3ls>` (`--help` for the options).

## Install

Download a binary for Linux, macOS or Windows from the [releases](https://github.com/konimarti/c3f/releases).

Or build and install it with [c3c](https://github.com/c3lang/c3c) 0.8.5 or later:

```sh
git clone --recurse-submodules https://github.com/konimarti/c3f && make -C c3f install PREFIX=$HOME/.local
```

## Use

```sh
c3f file.c3                # print the formatted file
c3f -w src/                # format files and directories in place
c3f --check src/           # list files that would change (exit 1 if any)
c3f --verify -w src/       # also lex each result again and compare its tokens with the input
c3f --diff src/            # show the changes as a unified diff
c3f - < file.c3            # stdin → stdout (--stdin-filename for the config lookup)
c3f --print-config file.c3 # the options in effect, and where they come from
c3f -w --exclude 'gen/*' .  # skip paths matching a glob
```

`// c3f off` … `// c3f on` leaves a region untouched; `code; // c3f off` leaves just that line. Exit status: 0 ok, 1 `--check` found
changes, 2 usage or I/O error, 3 `--check` found a place it kept as written (`man c3f` has the details).

## Editors

Every editor integration does the same thing: it pipes the buffer through

```sh
c3f --stdin-filename <path> -
```

The formatted file comes out on stdout, notes (such as an unclosed bracket) on stderr.
`--stdin-filename` sets the path used to find `.editorconfig` and in messages; the file itself is not read.
The setups below cover `.c3`, `.c3i` and `.c3t` files.

| Editor | How | Format on save |
|---|---|---|
| [Vim](#vim) | [c3.vim](https://github.com/konimarti/c3.vim) (or `.vimrc` function) | `g:c3_fmt_autosave = 1` |
| [Neovim](#neovim) | conform.nvim | `format_on_save` |
| [Helix](#helix) | `languages.toml` | `auto-format` |
| [VS Code](#vs-code) | C3 extension | `editor.formatOnSave` |
| [JetBrains IDEs](#jetbrains-ides) | External Tool | File Watcher |

### Vim

**With [c3.vim](https://github.com/konimarti/c3.vim) (recommended):**

[c3.vim](https://github.com/konimarti/c3.vim) provides the `:C3Format` command and handles `c3f` natively. To format on save, add to `.vimrc`:

```vim
let g:c3_fmt_autosave = 1
```

**Without plugins:**

Add to your `.vimrc`. The buffer is only replaced if c3f succeeds, and its notes are shown as
warnings:

```vim
function! C3fFormat() abort
	let l:err = tempname()
	let l:out = systemlist('c3f --stdin-filename ' . shellescape(expand('%')) . ' - 2>' . shellescape(l:err), getline(1, '$'))
	if v:shell_error == 0 && l:out !=# getline(1, '$')
		let l:view = winsaveview()
		call setline(1, l:out)
		if len(l:out) < line('$') | silent execute (len(l:out) + 1) . ',$delete _' | endif
		call winrestview(l:view)
	endif
	for l:msg in readfile(l:err)
		echohl WarningMsg | echomsg l:msg | echohl None
	endfor
	call delete(l:err)
endfunction
autocmd BufWritePre *.c3,*.c3i,*.c3t call C3fFormat()
```

### Neovim

With [conform.nvim](https://github.com/stevearc/conform.nvim). The `vim.filetype.add` line makes
sure all three extensions get the `c3` filetype, also on Neovim versions that do not detect it:

```lua
vim.filetype.add({ extension = { c3 = "c3", c3i = "c3", c3t = "c3" } })

require("conform").setup({
	formatters = { c3f = { command = "c3f", args = { "--stdin-filename", "$FILENAME", "-" } } },
	formatters_by_ft = { c3 = { "c3f" } },
	format_on_save = { timeout_ms = 500 },
})
```

### Helix

Helix 25.07 or later, in `languages.toml`:

```toml
[[language]]
name = "c3"
file-types = ["c3", "c3i", "c3t"]
formatter = { command = "c3f", args = ["--stdin-filename", "%{buffer_name}", "-"] }
auto-format = true
```

### VS Code

1. Install the C3 extension (`c3.vscode-c3`).
2. Set `c3.format.path` to the full path of c3f. On Windows, double the backslashes in
   `settings.json`: `"C:\\Users\\you\\bin\\c3f.exe"`.
3. Turn on `editor.formatOnSave` for `[c3]`. The extension's default is `false`.
4. Only if your version of the extension does not already treat `.c3i` and `.c3t` as C3 (0.4.1
   does), map them with `files.associations`.

Formatting is on by default (`c3.format.enable`). All of it is in
[`contrib/vscode/settings.json`](contrib/vscode/settings.json).

The extension calls `c3f --stdin --stdout --stdin-filepath=<file>`, which c3f accepts for this
purpose. With a custom path it still compares the `--version` of the binary with the latest
c3fmt release and may offer "New version of c3fmt available"; *Ignore* is enough, the configured
path stays in use.

### JetBrains IDEs

IntelliJ IDEA, CLion and the others, with the C3 plugin:

- **On demand:** add an External Tool (*Settings | Tools | External Tools*) that runs
  `c3f -w $FilePath$`.
- **On save:** add a File Watcher with the same program and arguments. Give it a custom scope
  with the pattern `file:*.c3||file:*.c3i||file:*.c3t`, so that it runs on all three extensions
  whichever ones the plugin's file type knows.
- **Matching the plugin's style:** [`contrib/intellij.editorconfig`](contrib/intellij.editorconfig)
  has the c3f settings that reproduce the C3 plugin's default formatting, and the exact
  External Tool and File Watcher settings.

## CI and git hook

**CI.** Fail the build if anything is not formatted:

```yaml
- run: c3f --check .
```

**Git hook.** `c3f --git-hook` installs a pre-commit hook that refuses commits whose staged C3 files
(`.c3`, `.c3i`, `.c3t`) are not formatted ([`contrib/pre-commit`](contrib/pre-commit)). An existing
hook is left as it is.

## Configure

Options come from `.editorconfig` (the nearest file wins) and `--set key=value`:

```ini
[*.{c3,c3i,c3t}]
c3f_style = strict            # strict (default), stdlib or knr
indent_style = tab
max_line_length = 100
c3f_line_breaks = wrap        # break the lines over the limit (reflow: lay multi-line statements out again)
```

| Option | What it does |
|---|---|
| `c3f_style` | `strict` (default): tabs, Allman braces, one form where the stdlib itself varies (`Foo* p`, `{ 1, 2 }`, `s[a:b]`). `stdlib`: the standard library's spacing as written. `knr`: K&R braces. Import sorting is opt-in (`c3f_sort_imports`), in every style. |
| `max_line_length`, `c3f_line_breaks` | `keep` (default) never moves your line breaks; `wrap` breaks only the statements with a line over the limit; `reflow` also lays out multi-line statements again; `wrap_rewrite` is `wrap` plus two changes that add tokens: a string that is still too long is split into `"a " "b"`, which the compiler joins, and a braceless `if`/`else`/`while`/`for`/`foreach` body that is too long for its line gets `{ }` and its own line (c3c does not allow the body of an `if` on the line after it). The joined value and the added braces are checked. |
| `indent_style`, `indent_size`, `tab_width` | `tab`, 4, 4. |
| `c3f_sort_imports` | `off`, `lines`, `lists`, `all`, `split` (one module per `import`). |
| `c3f_align`, `c3f_align_comments` | `keep` leaves alignment of declarations and trailing comments as written; `decls` and `always` apply it; `off` removes it. |

All options and their values are in the man page: `man c3f` (source: [`c3f.1.scd`](c3f.1.scd)).
Every option with a before / after example: [`doc/options.md`](doc/options.md).

## License

MIT, see [LICENSE](LICENSE).
