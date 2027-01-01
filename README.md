# hay.nvim

Find files and search their contents in Neovim with [Hay](https://github.com/anoopkcn/hay). The picker shows a prompt at the top of the editor and a list of matches below it.

The border above the prompt shows the matching mode and the number of matches, as in `-l, 32 matches`. A plus sign, as in `128+ matches`, means there may be more, because the search is still running or Hay did not report the number.

Both pickers load up to 128 matches at a time. Move down from the last row to load more when Hay reports a total. Hay 0.18.0 supports paging at any memory budget. With Hay 0.17.1, grep can load more matches only when every file fits in the cache.

## Setup

We recommend [Hay 0.18.0](https://github.com/anoopkcn/hay/releases/tag/v0.18.0) or later for lower memory use and paging in large projects. The minimum version is 0.16.0, which introduced `--glob`. With an older version, the picker closes and asks you to update. Run `hay --version` to check which version is on your `PATH`.

To build Hay from source, run `zig build --release` in the Hay checkout and add its `zig-out/bin` directory to your `PATH`.

If you keep this checkout in `~/develop/hay.nvim`, add the following to `init.lua`. Omit the first line if your plugin manager already loads the plugin.

```lua
vim.opt.runtimepath:prepend(vim.fn.expand("~/develop/hay.nvim"))

vim.keymap.set("n", "<leader>ff", function()
    require("hay").find_files()
end, { desc = "Find files" })

vim.keymap.set("n", "<leader>fg", function()
    require("hay").grep()
end, { desc = "Search file contents" })

vim.keymap.set("n", "<leader>fw", function()
    require("hay").grep({ query = vim.fn.expand("<cword>") })
end, { desc = "Grep word under cursor" })

vim.keymap.set("n", "<leader>fW", function()
    require("hay").grep({ query = vim.fn.expand("<cWORD>") })
end, { desc = "Grep WORD under cursor" })
```

## Choose what to search

Both pickers start in the current window's working directory. Use `path` to search a directory or to restrict grep to one saved file. Relative paths start at `cwd` if you set it. Absolute paths and paths starting with `~/` also work.

```lua
local hay = require("hay")

hay.find_files({ path = "nvim", query = "init" })
hay.grep({ path = "nvim", query = "mytext" })
hay.grep({ path = "nvim/init.lua", query = "mytext" })
```

Each call opens a picker. To search the current file, pass its name before the picker opens.

```lua
require("hay").grep({ path = vim.api.nvim_buf_get_name(0) })
```

## Switch matching modes

Grep first opens in literal mode, so `readConfig(value)` matches that exact text, including the parentheses. File search first opens in fuzzy mode, so `hypck` matches `lua/hay/picker.lua`.

Press `Alt-Tab` to cycle from literal to regex to fuzzy and back to literal. The border above the prompt shows `-l` for literal, `-e` for regex or `-z` for fuzzy. Switching modes keeps your query and marks. Each picker remembers its last `Alt-Tab` selection, including after you restart Neovim. The selections are saved in the `hay` folder inside `stdpath("state")`. If several Neovim instances are open, each one keeps its own selection and a new instance starts with the latest one.

To override the remembered mode for one call, set `literal`, `regex` or `fuzzy` to `true`. Setting more than one to `true` reports an error and leaves the picker closed. To open grep in fuzzy mode every time, use `require("hay").grep({ fuzzy = true })` in your key mapping.

If you pass only `false` values for the mode options, `fuzzy = false` selects literal matching. Passing just `literal = false`, `regex = false` or both still selects fuzzy matching.

Literal and regex searches return matches in input order and respect case. Set `ignore_case = true` to ignore ASCII case in any mode.

```lua
require("hay").grep({ path = "src", query = "readConfig(", literal = true, ignore_case = true })
require("hay").grep({ path = "src", query = "^pub fn ", regex = true })
require("hay").grep({ path = "src", query = "rdcfg", fuzzy = true })
require("hay").find_files({ query = [[\.lua$]], regex = true })
```

If your desktop intercepts `Alt-Tab`, you can open a picker directly in the mode you want with these options. If a pattern is incomplete, the picker shows the error while you edit it.

## How the session works

The first picker starts one Hay process. Both pickers reuse it for the same directory. Hay reads files as you search their contents. Switching pickers or matching modes, changing the query or adjusting `ignore_case` or `limit` keeps the same process. Changing `memory` or `max_file_size` rebuilds the grep cache.

By default, Hay 0.18.0 keeps up to 32 MiB of file summaries and reads source text on demand. Summaries let later literal and regex searches skip files that cannot match. A positive `memory` setting also caches source text and indexes, which can speed up repeated searches, especially fuzzy grep. Hay 0.17.1 defaults to a 256 MiB text and index budget.

Changing directories, targeting a single file or changing `hidden` or `no_ignore` replaces the session. If Hay exits unexpectedly during a search, the plugin retries once. Call `require("hay").stop()` to close the picker and release both caches. Exiting Neovim also stops Hay.

## Find a file

Press `<leader>ff` and start typing a file name or path.

| Key | Action |
|---|---|
| `Ctrl-n` or `Down` | Move down. |
| `Ctrl-p` or `Up` | Move up. |
| `Tab` | Mark or unmark the current file and move down. |
| `Shift-Tab` | Mark or unmark the current file and move up. |
| `Alt-Tab` | Cycle through fuzzy, literal and regex matching. |
| `Enter` | Open the marked files, or the current file if none are marked. |
| `Ctrl-q` | Open a quickfix list with the marked files, or the current file if none are marked. |
| `Esc` or `Ctrl-c` | Close the picker and discard the marks. |

A `+` marks each selected file. The number of marked files appears above the prompt and includes files hidden by the current query, so you can mark files across several searches. Press `Enter` to open the first file you marked in the original window. Neovim adds the rest to the buffer list in the order you marked them.

By default Hay searches the current window's working directory and skips hidden files. It also skips files excluded by Git ignore rules, your global Git ignore file or `.ignore` files. It loads up to 128 paths at a time. You can choose a directory and an initial query, include hidden files with `hidden = true` or skip ignore rules with `no_ignore = true`.

```lua
require("hay").find_files({ cwd = "~/develop", query = "initlua" })
```

Reopening the picker with an empty prompt shows the cached list immediately while Hay checks for file changes in the background. You can keep typing during the scan. Both `Enter` and `Ctrl-q` wait for the updated results. If the selected file disappears, the picker stays open. Marks clear when you close the picker.

## Search file contents

Press `<leader>fg` and type the text to find. Literal searches respect case and spaces. In fuzzy mode, `rdcfg` finds `readConfig(value)`. A space separates terms that must appear on the same line. A fuzzy term with an uppercase letter is case-sensitive.

With the cursor on `readConfig` in `readConfig(value)`, press `<leader>fw` to search for `readConfig` or `<leader>fW` to include the punctuation and search for `readConfig(value)`. You can edit either query.

Each row shows the path, line number, byte column and matching text. Use the same movement and marking keys as file search. Press `Enter` to jump to the first matched character. If you mark results, `Enter` opens the first one and puts all marked locations in the quickfix list.

Press `Ctrl-q` to open the quickfix window without jumping to a match. The list contains the marked locations in marking order, or the current match if you have no marks.

Leave `memory` unset to use Hay's default. To enable a 64 MiB cache for repeated searches, pass a budget when opening grep.

```lua
require("hay").grep({ cwd = "~/develop", memory = 64 })
```

| Option | Default | Meaning |
|---|---|---|
| `cwd` | Window's working directory | Base directory for relative paths. |
| `path` | `cwd` | Directory or single file to search. |
| `query` | `""` | Initial text in the prompt. |
| `literal` | Remembered mode | Match an exact substring for this call. |
| `regex` | Remembered mode | Match a regular expression for this call. |
| `fuzzy` | Remembered mode | Rank fuzzy matches for this call. |
| `ignore_case` | `false` | Ignore ASCII case even when the query contains uppercase letters. |
| `memory` | Hay default | Cache budget in MiB for text, indexes and summaries. Set to `0` to disable these caches. The process also uses memory for file names, metadata and results. |
| `max_file_size` | `1048576` | Maximum file size in bytes. |
| `limit` | `128` | Number of matches to load at a time, from 1 to 128. |
| `hidden` | `false` | Include dotfiles and hidden directories. |
| `no_ignore` | `false` | Include files excluded by Git ignore rules, your global Git ignore file or `.ignore` files. |

Grep reads saved UTF-8 files. Unsaved buffer edits are excluded. You can name a hidden or ignored file directly. If you pass an empty path or a path that does not exist, the picker reports an error. Results can appear during the initial scan. Enter waits for the current query to finish so it opens the final selection.

The picker reuses results for recent queries and refreshes them when you save a file in Neovim. If another program edits a file, reopen the picker to check for changes.

## Tests

Run the integration tests from this directory with the [required Hay build](#setup) on your `PATH`.

```sh
nvim -l tests/run.lua
```

To compare a fresh file picker with a reopened one, measure the time until the first results reach the buffer and the time until the background refresh finishes. Both benchmarks exclude drawing the terminal screen.

```sh
nvim --headless -u NONE -i NONE -n -l tests/bench_files.lua ~/develop
```

For grep, choose a source tree that fits in the cache and queries with matches. This measures the time from editing the prompt through updating the result buffer and its highlights. Each run starts a new session, waits for loading, types the query without its last character and times the last edit. The second measurement goes back one character and repeats the edit.

```sh
nvim --headless -u NONE -i NONE -n -l tests/bench_grep.lua ../hay/src query match
```

## License

hay.nvim uses the [MIT license](LICENSE).
