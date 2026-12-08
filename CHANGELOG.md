# Changelog

What changed in each release of the GitHub Issues plugin, newest first.
Versions follow [Semantic Versioning](https://semver.org/). The top
released heading is the bundle’s version, and `release.command` turns
the `[Unreleased]` section into the release and its GitHub notes (see
RELEASING.md). Write for people using the plugin: what changed for
them, not how.

## [Unreleased]

## [0.3.0] — 2026-12-08

Name many glyphs at once: `/*.subs` stands for every glyph with a
`.subs` suffix.

### Added

- **Wildcards in glyph names.** `*` stands for any characters:
  `/*.subs` means every glyph with a `.subs` suffix, `/a*` every glyph
  whose name starts with `a`, `@Bold/*.sc` the small caps in Bold. The
  glyphs it matches show among the issue’s mentioned glyphs and count
  for the current glyph filter and `/name` search, as if each were
  written out; click the name to open them all. Searching for
  `/*.subs` finds issues about any of them. With two stars in one
  paragraph, write `\*` (`/\*.subs`) or use backticks, so GitHub
  doesn’t read them as italics.

## [0.2.0] — 2026-12-04

Open a master’s glyphs as one string, and reach glyphs by tag or
color. Changes made on GitHub show as soon as you switch back to
Glyphs.

### Fixed

- **Changes made on GitHub show when you come back.** Switching back to
  Glyphs syncs the panel at once, so a task you checked off on GitHub no
  longer shows unchecked for minutes while the panel says “Synced just
  now”.
- **Checked boxes stay checked.** A task checked off in the panel while
  it was syncing no longer flips back until the next sync.

### Changed

- **Glyphs mentioned in comments count.** A glyph written as `/a` in a
  comment now shows among the issue’s mentioned glyphs, in the list and
  at the top of the issue, and the glyph filter and `/name` search find
  the issue by it.
- **Mentioned glyphs in one row.** At the top of an issue, glyphs that
  don’t fit in one row scroll sideways; arrows at the edges page through
  them.
- **The glyph button types at the cursor.** The current glyph’s `/name`
  now goes in where the cursor is, rather than at the end of the text,
  and the cursor then follows it, so you can keep typing. No space is
  added after it.

### Added

- **Mention the current glyph in its master.** With the Layer checkbox
  beside the glyph button, the button writes `@Bold/a`, in the master
  you’re editing. If the cursor is already in that master’s glyphs
  (`@Bold/a`), it just adds the next one: `@Bold/a/b`.
- **Open a run as a string.** Click `@Bold` in `@Bold/a/b/c` to open
  `abc` in Bold in one Edit tab, repeats included (`@Bold/H/H/o/H/H`).
  ⌥-click any glyph of a run, with or without a master, to do the same.
- **Glyphs by tag or color.** Write `tag:wip` for the glyphs tagged
  “wip”, `color:red` (or `colour:red`) for those with the red color
  label. Click one to open its glyphs; the issue shows them with its
  mentioned glyphs. `tag:` and `color:` suggest the font’s tags and
  colors as you type. They don’t count for the current glyph filter or
  `/name` search.

## [0.1.2] — 2026-11-02

Check/uncheck tasks by clicking their box directly.

### Added

- **Check off tasks.** Click a task list box in an issue or comment to
  check or uncheck it, as on GitHub.
- **Task progress in the list.** Issues with a task list show how many of
  their tasks are done.

## [0.1.1] — 2026-10-27

Glyphs can now be referenced in a specific master, and glyph mentions
only count when written with a slash.

### Changed

- **Glyph mentions need a slash.** Only names written as `/a` count as
  glyph mentions. Too many false positives otherwise.

### Added

- **Glyphs in a master.** Write `@Bold/a/b` to reference `a` and `b` in the
  master Bold. `@` suggests the font’s masters before collaborators. Write
  multiple masters and glyphs space-separated: `@Bold/a/b @Regular/a/c`.

## [0.1.0] — 2026-10-26

Initial release. A floating panel in Glyphs that shows the GitHub issues
of the current font and allows issue management without leaving Glyphs.

### Added

- **The current font’s issues.** *Window → GitHub Issues* finds the
  font’s git repository and its GitHub remote and lists the open and
  closed issues, with search, a *Current glyph* filter for issues that
  mention the current glyph, its variants, or glyphs that use it as a
  component, and a menu to filter by label, assignee and milestone and
  to sort as on GitHub (newest, recently updated, most commented …).
- **Glyphs in issues.** Glyph names mentioned in an issue (`/a`, or
  plain title words) show as outlines and open in an Edit tab.
- **Activity.** Comments and history of the issues, as a timeline.
- **Comment, close, reopen, create.** A comment box (⌘↩ to post), *Close
  with comment*, a button that adds the selected glyphs’ names, images
  pasted or dropped in and uploaded to GitHub and a form for new issues
  with labels.
- **Edit, label, assign, delete.** Access additional options through an
  issue’s *⋯* menu.
- **Suggestions while typing.** `@` suggests people, `#` issues and `/`
  glyph names from the font, with their outlines.
- **Sign-in** with a token kept in the Keychain, or an existing `gh`
  login.
