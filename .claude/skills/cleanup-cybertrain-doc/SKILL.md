---
name: cleanup-cybertrain-doc
description: Use when the user asks to clean up, tidy, audit, refresh or prune CyberTrain's documentation under docs/ — delete docs/superpowers, update or delete outdated statements in the guides and other documents, cut docs/design.md down to what is true of the code today, or bring docs/spinel-feedback.md up to date against matz/spinel. Also for "ドキュメント整備", "docs を整理して", "design.md を見直して", "spinel-feedback を最新にして". Runs the tracks as parallel workflows.
---

# Clean up CyberTrain's documentation

Four tracks, run at the same time as four workflows; then the tracks that
mend what those found; then the pull requests:

| Track | What it does | Files it owns |
|---|---|---|
| `superpowers` | Deletes `docs/superpowers/` and rewrites the comments that cite it | `docs/superpowers/`, the citing files in `cybertrain/`, `test/`, `script/` |
| `docs` | Audits every other document against the code, updates or deletes what is outdated | `docs/**` except the two below; the guides' translations |
| `design` | Rewrites `docs/design.md` to describe the code as it is; history, reasons, rejected alternatives and anything unconfirmed go | fragments of `docs/design.md` |
| `spinel` | Brings `docs/spinel-feedback.md` up to date against a clone of matz/spinel, then joins and reconciles it | fragments of `docs/spinel-feedback.md`, then the document |
| `dangling` | After the others: rewrites lines that cite a deleted `D<n>` entry | whatever `check-refs` lists |
| `stale` | After the others: corrects the stale text they found outside the documents (comments in the code, rules in `spikes/NOTES.md`) | the files their notes name |
| `workarounds` | Last, on a clean tree, one item at a time: removes a workaround whose Spinel fix the pin carries, and closes the item | the framework, its tests, `spikes/`, the register |

The driver is [workflow.js](workflow.js), one script that takes `args.task`.
Its prompts hold the rules; read its `SHARED`, `DESIGN_POLICY` and
`SPINEL_POLICY` constants before launching, and edit them there when the user
wants a different policy. Paths below are relative to the repository root.

Invoking this skill is the user's request for multi-agent workflows. Say what
it costs before launching, and run fewer tracks if the user asked for fewer.
One full run on 2026-12-22:

| Track | Agents | Subagent tokens | Wall clock |
|---|---|---|---|
| superpowers | 2 | 0.2 M | 6 min |
| docs (31 documents) | 91 | 11 M | 30 min |
| design (38 fragments) | 76 | 10 M | 34 min |
| spinel (147 items, 34 fragments) | 94 | 15 M | 37 min |

## What the rules are

Three rulings carry most of the result. They are in `workflow.js`; these are
their short forms.

- **A statement about CyberTrain that the code does not confirm is deleted.**
  The evidence is the code at HEAD and the pinned packages' sources, not
  another document.
- **A statement about anything else is left alone unless the code
  contradicts it.** How Caddy, kamal-proxy, a cloud provider, MySQL, Propshaft
  or the operating system behaves, a machine requirement, a measured time or
  size: this repository cannot settle those, and "not confirmable here" is not
  "outdated". Without this rule the docs track deletes them (it did, on the
  first run, and 33 passages had to be put back).
- **`docs/design.md` keeps what the framework does now and nothing else.**
  Each `D<n>` entry keeps its number and heading and becomes a description
  with the files that enforce or test it. Reasons argued from the past,
  rejected alternatives, revisions, measurements and plans go even when they
  are accurate. Sections that are history or plans go whole.

## Who does the work, who reviews

The work is done by Sonnet or Haiku, and Opus reviews every piece of it.
The review is the gate: the reviewer is told the work came from a smaller
model, corrects it in place, and redoes a piece that is past correcting.
With that gate the cheaper model's work does not have to be right the first
time, so this is the default and most runs should not change it.

`workflow.js` holds the tiers in `M`:

| Tier | Default | Used for |
|---|---|---|
| `work` | sonnet | auditing a document against the code, rewriting, translating |
| `light` | haiku | mechanical extraction (the rows of the item register) |
| `research` | sonnet | where a Spinel item stands in matz/spinel's history |
| `review` | opus | the gate on every edited file and fragment, and the reconciling of `docs/spinel-feedback.md` |

You may give work to Opus when you judge it will come out better or cheaper
that way. Decide from what is in front of you, not from a fixed list:

- **For a whole track**, pass `"models": {"work": "opus"}` (or `research`,
  `light`) in that track's args.
- **For one piece**, add `"model": "opus"` to that document's or fragment's
  entry in `args.docs` / `args.fragments`.

When that is worth it:

- **The review cannot see the mistake.** A reviewer reads a diff and checks
  what is there. It does not notice an upstream fix the research never
  found, since nothing in the fragment points at it. Research is where the
  gate is weakest. The first run used `research: opus` and every one of 147
  items came back with a status and its evidence.
- **Other pieces are built on this one.** The top of
  `docs/spinel-feedback.md` and its "Item register" (fragments `000` and
  `001`) set terms the rest relies on; the first run gave those two to Opus.
- **The reviews say so.** Every track returns `quality` (`good`,
  `corrected`, `redone`) and the list of pieces the reviewer redid.
  `corrected` is the gate working, not a reason to change tiers: on the
  first run Opus made real corrections to 33 of 38 design fragments and 30
  of 34 Spinel fragments that Sonnet wrote, and redid none. `redone` is the
  signal. If a good share of a track's pieces were redone, Opus is doing
  that work anyway after paying for a draft: run what is left of that kind
  with `work: opus`. If nearly everything is `good`, a later track of the
  same kind can go a tier down.

The tracks do not finish together, so use the first results to set the
later launches (`dangling`, and any re-run of failed pieces). Keep `review`
on Opus whatever else changes: work without the gate is not what this skill
promises. Say in your report which tier did what and what the reviews found.

## 1. Prepare

Start from a clean tree on a branch of its own. Record the baseline:

```bash
ruby .claude/skills/cleanup-cybertrain-doc/scripts/check-refs
```

On an untouched tree this lists one `decisions` line that is not a citation
(`test/logger_lines.rb`, `D800`) and one `links` line for a generated file
(`docs/api/README.md`, `top-level-namespace.html`). Those two are not yours
to fix. Anything else it lists was left by work since the last run.

`docs/superpowers/` was deleted by the first run. Skip the `superpowers`
track unless the directory is back (`ls docs/superpowers`): design specs and
plans written there while a feature is built are what it removes once the
feature has landed.

Split the two large documents into fragments (neither fits in one agent's
context, and two agents cannot edit one file). The fragments go under the
repository's `tmp/`, which git ignores and every agent can write:

```bash
S=.claude/skills/cleanup-cybertrain-doc/scripts; W="$PWD/tmp/cleanup-doc"; rm -rf "$W"; mkdir -p "$W" && ruby $S/fragments split docs/design.md "$W/design" >/dev/null && ruby $S/fragments split docs/spinel-feedback.md "$W/feedback" >/dev/null; git status --short | head -3
```

The args for the two tracks, each on one line (`dir` and `fragments`):

```bash
ruby .claude/skills/cleanup-cybertrain-doc/scripts/fragments args tmp/cleanup-doc/design
```

Read the list before you pass it. The fragments follow the document's
order, not its numbering: `D<n>` entries are not all in numeric order, and
two of them (D162, D163) sat under the heading of section 14 when this was
written. Say so in that fragment's `first` / `last` when a fragment's
section title would mislead the agent about what is in it.

Clone matz/spinel with the fork's tags, outside the repository. Run it in
the background: it takes four to five minutes and 1.2 GB, and needs
`github.com` allowed.

```bash
mkdir -p "$TMPDIR/cdoc" && cd "$TMPDIR/cdoc" && git clone --quiet https://github.com/matz/spinel spinel-full && cd spinel-full && git remote add fork https://github.com/saeki-mototsune/spinel && git fetch --quiet --tags fork && git log -1 --format='%h (%ci)' origin/HEAD && pwd -P
```

The pin and whether a build of it is installed:

```bash
ruby -e 'load "cybertrain/version.rb"; puts Cybertrain::SPINEL_TAG' && spinel --version
```

Pass `spinelBin` to the spinel track only when `spinel --version` names the
pin. Otherwise leave it out: every status is then recorded as "read", which
the document's conventions allow and the prompts enforce.

The docs track's list of documents, each with the translations that must
change with it:

```bash
ruby .claude/skills/cleanup-cybertrain-doc/scripts/check-refs --docs
```

## 2. Launch the four tracks together

Four `Workflow` calls in one message (three when there is no
`docs/superpowers/`), each with `scriptPath` set to the
absolute path of `.claude/skills/cleanup-cybertrain-doc/workflow.js` and
these `args` (real JSON values, not strings):

| Track | `args` |
|---|---|
| superpowers | `{"task": "superpowers"}` |
| docs | `{"task": "docs", "docs": <output of check-refs --docs>}` |
| design | `{"task": "design", "dir": ..., "fragments": ...}` from `fragments args` |
| spinel | `{"task": "spinel", "dir": ..., "fragments": ..., "spinel": "<clone path>", "pin": "<SPINEL_TAG>", "upstream": "<hash (date) of origin/HEAD>", "today": "<YYYY-MM-DD>", "spinelBin": "<optional>"}` |

Four workflows, not one, because the cap on concurrent agents is per
workflow.

CLAUDE.md says stages that write to the shared tree run one agent at a time,
because agents that commit or build share the git index and `build/`. These
tracks run side by side all the same, and stay inside that rule's reason:
every agent is told to edit only its own files, to run no git command that
writes, and not to run the gate, `spin` or anything that writes `build/`.
Nothing is committed until every track has finished. Do not commit, stash or
switch branches yourself while a track is running.

## 3. Join, then mend what dangles

Read each track's result when it arrives, not only the last one. A
notification shows the start of the result; the whole of it is in the output
file the notification names.

The spinel track joins `docs/spinel-feedback.md` itself and has one Opus
agent reconcile the sections with each other (`joined: true` in its result).
It does not when a fragment failed: re-run the track with only the failed
fragments in `args.fragments`, since joining a failed fragment puts the old
text back.

Join `docs/design.md` yourself when the design track has returned with
`failed` empty, and see what was deleted from the file, not from the agents'
reports:

```bash
ruby .claude/skills/cleanup-cybertrain-doc/scripts/fragments join tmp/cleanup-doc/design docs/design.md && ruby .claude/skills/cleanup-cybertrain-doc/scripts/fragments headings docs/design.md
```

When all four have returned, list what now dangles:

```bash
ruby .claude/skills/cleanup-cybertrain-doc/scripts/check-refs
```

- `decisions` rows in `docs/design.md` itself, and `links` rows, are yours
  to fix by hand. A heading the design track retitled (dates leave the
  titles) breaks every `design.md#d74-...` link to it; `links` lists them.
- `decisions` rows in other files go to the fifth track, `{"task":
  "dangling", "refs": <the "decisions" array of check-refs --json>}`. With
  only a few rows, fix them by hand instead: the first run deleted two
  entries and left one citation.

A track's result may carry `proposeDelete` (a whole document that records
only finished work) and `unresolved`. Whole-file deletions are the user's
call: list them with the reasons and ask. `unresolved` often names stale
text in files no track owns (a comment in `cybertrain/`, a rule in
`spikes/NOTES.md`): step 5 corrects those.

## 4. Check

```bash
ruby .claude/skills/cleanup-cybertrain-doc/scripts/check-refs
```

```bash
script/check-guide-i18n >/dev/null 2>&1; echo guide-i18n=$?; script/check-docs-i18n >/dev/null 2>&1; echo docs-i18n=$?; script/guide-pages --out "$TMPDIR/cleanup-pages" 2>&1 | tail -3
```

```bash
script/gate 2>&1 | tail -2
```

`check-refs` must be back to the baseline's two rows. `script/guide-pages`
fails on a broken link in the guides. `script/gate` needs the sandbox off
(see Gotchas).

Then read the diff yourself before reporting: the agents' summaries are
claims. Read the diff of two or three documents whole (`docs/deploy.en.md`
is a good one: it is where a rule applied too widely shows first), sample
rewritten `D<n>` entries against the code, grep `docs/design.md` for what
should be gone ("Rejected", dates, "previously"), and read the top of
`docs/spinel-feedback.md` and its "Item register".

## 5. Correct the stale text the tracks found elsewhere

While checking documents against the code and against matz/spinel, the
agents notice text that is wrong in files no track owns: a comment in
`cybertrain/` that calls a call blocking which Spinel now offloads, a rule
of `spikes/NOTES.md` that describes code since rewritten. They return it in
`unresolved`. Save each track's whole result (the notice shows only its
start; the output file it names has the rest):

```bash
ruby .claude/skills/cleanup-cybertrain-doc/scripts/result <output file from the notice> tmp/cleanup-doc/result-spinel.json
```

It prints the track's quality counts, what failed and how many notes it
carries. Then launch the `stale` track with the saved files:

`{"task": "stale", "notes": ["tmp/cleanup-doc/result-docs.json", "tmp/cleanup-doc/result-design.json", "tmp/cleanup-doc/result-spinel.json"]}`

One agent sorts the notes by file and drops those that are about the
documents themselves or that it cannot find; then each file gets a writer
and an Opus review. It changes text only (in Ruby, comments, with the line
count kept), and where a record and the code disagree it corrects the
record. Notes that ask for behaviour to change come back in `notText`:
those belong to step 7 or to the user. It runs under the same rules as the
first four tracks, so it can start as soon as they have all returned. Run
the checks of step 4 again after it.

## 6. Commit the documentation

Do this without waiting to be asked: the skill ends in a pull request. One
commit per track, in the shape [CONTRIBUTING.md](../../../CONTRIBUTING.md)
"Commits" gives, each passing the gate: `docs/superpowers` and its
citations; the documents under `docs/` with their translations;
`docs/design.md` with the citations mended for it; `docs/spinel-feedback.md`
with the pointers into it; the stale text; and last, alone, anything under
`.github/` (step 8 says why). Several tracks edit the same documents, so a
file goes to the commit of the track that owns it. Add files by path, never
`git add -A`: `.claude/` and `tmp/` are not part of this change.

## 7. Remove the workarounds the pin no longer needs

The spinel track's result counts the items "fixed in the pin with the
workaround still in place" (37 on the first run). The `workarounds` track
takes them one at a time: it runs the item's program on the pin, and only
if that prints CRuby's output does it remove the workaround, name or add
the compiled test, run the gate and the tests that exercise the change, and
record the item as closed the way the "Item register" defines closing. An
Opus review repeats the run and the tests, then makes one commit for the
item, or undoes all of it.

It needs what the other tracks do not:

- **A build of the pin.** `spinel --version` must name
  `Cybertrain::SPINEL_TAG`. If it does not, tell the user that `cybertrain
  setup` builds it (a few minutes) and that this step waits for it; go on
  to step 8 with the documentation. The track refuses to start without
  `spinelBin`.
- **A clean tree**, so step 6 comes first. Each item starts from a clean
  tree and leaves one.
- **A branch of its own**, cut from the documentation branch: this is code,
  and the documentation pull request should not wait for it.

`{"task": "workarounds", "result": "tmp/cleanup-doc/result-spinel.json", "spinelBin": "<path>", "pin": "<SPINEL_TAG>", "today": "<YYYY-MM-DD>"}`

Add `"only": ["K", "M"]` to try a few first, which is the way to start: the
track is one workflow whose agents run in sequence (they build, and they
share the git index), so thirty-seven items take hours. Consider `"models":
{"work": "opus"}` here: the work is a code change under a compiler's
constraints, and a failed attempt costs a build.

What comes back, per item:

| Outcome | Meaning |
|---|---|
| `removed` | Committed: the workaround is gone and the item is closed |
| `still-differs` | The program does not print CRuby's output on the pin. The research only read the fix; the status line now says it was run, and that is committed alone |
| `kept-public` | The roundabout form is something applications write (`new_action`, the explicit route mapper). It is the API now and stays |
| `kept-too-wide` | More than about ten files, or a subsystem's structure: listed for a person to plan |
| `not-found`, `failed` | Nothing changed; the report says why |
| `blocked` | A dirty tree, or the sandbox refused `spin`: the track stops |

This track was written from the first run's results and has been through
`mock-run.mjs` only. No build of the pin was installed on that run, so no
item has gone through it yet: read the first few items' commits closely.

## 8. Open the pull requests

A run takes hours and `main` moves under it. Before pushing, fetch `main`
(`git fetch https://github.com/saeki-mototsune/CyberTrain.git main` works
without credentials) and see what it would conflict with:

```bash
git merge-tree --write-tree --name-only HEAD FETCH_HEAD | grep CONFLICT
```

On the first run another pull request had merged in the meantime that
moved the pin and edited the same documents, and 47 files conflicted; `main`
moved once more while those were being resolved. At the start of a run, if
a change to the pin or to `docs/` is open or expected, wait for it.

When it conflicts, merge `main` into the branch (`git merge --no-commit
--no-ff FETCH_HEAD`), resolve with agents under the first tracks' rules
(they edit files and run no git command that writes; you stage and commit),
and check `main` again afterwards. What worked:

- **Read what `main` changed before deciding anything**: `git diff
  <merge-base> FETCH_HEAD --stat`, and the diff of each large document.
  Forty of the 47 files were translations whose only real conflict was the
  `source_sha256` line; `main`'s change to `docs/design.md` was six lines.
- **A guide and its four translations are one job**: settle the English
  page (a clean textual merge can still state the old rule in one sentence
  and the new one in the next), then make each translation say the same,
  then `script/check-guide-i18n --update-sha`. Sonnet resolves, Opus
  reviews.
- **`docs/design.md` keeps this skill's form.** Take this branch's side of
  every conflict, then turn what `main` added into present-tense statements
  in the entries it touched, and correct any sentence elsewhere that
  `main`'s change contradicts. Opus, from the diffs, not by reading the
  whole file.
- **`docs/spinel-feedback.md` keeps this skill's structure and takes
  `main`'s evidence.** A status a run settled replaces one that was only
  read; new items are added in every table that lists all items. One Opus
  agent reads the whole document and `main`'s diff, and a second reviews.
- **Tell the agents which side has the better evidence, and do not guess
  what it is.** The first run's brief said `main` had run programs "on the
  new pin"; the agents found the runs were on the previous tag and wrote
  that. Quote the other change's own commit message in the brief.

Then run step 4 again, commit the merge, and update the description: its
counts and its notes for the reviewer are about the tree before the merge.

Open one for the documentation branch (steps 1 to 6), and one for the
workarounds branch if step 7 committed anything. The "Item register" asks
for a pull request per closed item; one commit per item in one pull request
is this skill's shorter form of that. Say so in the description, and split
it if the user wants the register's rule to the letter.

1. Push the branch (`git push -u origin <branch>`). If it is refused for
   want of credentials, give the user that command to run and wait. If it
   is refused with "refusing to allow an OAuth App to create or update
   workflow", the stale track's comment edits under `.github/workflows/`
   are the cause, and the token in the remote's URL is what lacks the
   scope: the same `git push` fails for the user too. Keep those files in a
   commit of their own, last, push the commits before it (`git push -u
   origin HEAD~1:refs/heads/<branch>`) so the pull request can be opened,
   and tell the user the last commit needs a push with other credentials
   (on the first run the owner pushed it over SSH). That is why step 6
   commits `.github/` separately from the start.
2. Write the description to a file under `tmp/cleanup-doc/` with the Write
   tool (`$TMPDIR` is a different directory outside the sandbox, so a file
   written there in the sandbox is not found). Create the pull request
   outside the sandbox with `gh pr create --repo saeki-mototsune/CyberTrain
   --draft --base main --body-file <file>`, filling
   [.github/PULL_REQUEST_TEMPLATE.md](../../../.github/PULL_REQUEST_TEMPLATE.md).
   Draft, because on a draft only the Gate runs. The description carries
   what a reviewer cannot get from 100 changed files: the rulings under
   "What the rules are"; the `D<n>` entries and sections deleted from
   `docs/design.md`; how many Spinel items stand where, and that every
   status was read and none run (unless one was); which model tier did what
   and what the reviews found; what was restored or left for a person.
   A hook may stop the command to have you check for a duplicate among
   recent matz/spinel pull requests. This pull request is for CyberTrain's
   documents; look at the list, and if nothing there is this change, rerun
   as the hook says.
3. For the workarounds pull request, replace "this change" in the register
   rows with its number in one more commit, and list each item's outcome.
4. Report to the user with the links, and the same lists.

## Changing the workflow

`scripts/mock-run.mjs` runs `workflow.js` with stand-ins for the Workflow
tool's hooks: it catches syntax errors, a prompt that interpolates a missing
value, an `agent()` call that names no model tier, and a broken return
value, without spawning an agent. It prints each call's phase, model and
label. Run it after every edit to `workflow.js`.

```bash
node .claude/skills/cleanup-cybertrain-doc/scripts/mock-run.mjs superpowers | tail -3
```

For a track that takes args, write them to a JSON file and pass its path as
the second argument.

## Gotchas

- **A guide cannot change alone.** A change to `docs/guide/<name>.md` must be
  made in `ja/`, `zh/`, `ru/` and `fr/` in the same commit, then
  `script/check-guide-i18n --update-sha` records it; `docs/deploy.md` (the
  Japanese original) pairs with `deploy.en.md` and `deploy-kamal.md`. The
  gate fails otherwise. `check-refs --docs` attaches the translations to each
  document and the edit agents get them as their files.
- **`D<n>` numbers are identifiers.** More than 500 files name
  `docs/design.md`, most by decision number. An entry that survives keeps its
  number; nothing is renumbered. Deleting an entry is what creates work for
  the `dangling` track.
- **Agents working apart do not agree with each other.** Each fragment of
  `docs/spinel-feedback.md` states item statuses that other fragments state
  too; the first run's 34 fragment agents left 133 notes about each other's
  sections. That is why the spinel track ends with one agent reading the
  whole document. `docs/design.md` needs no such pass: its entries stand
  alone.
- **Other files cite sections of `docs/spinel-feedback.md` by name, in
  prose.** `spikes/NOTES.md` and `docs/performance-next.md` say things like
  `docs/spinel-feedback.md, "Rule 75"`. When that section goes, no link
  breaks and `check-refs` sees nothing. The reconciling agent returns these
  in `unresolved`; mend them by hand (three on the first run).
- **A comment inside a generator's template is output.** The heredocs in
  `cybertrain/cli/` hold the code `cybertrain generate` writes, comments
  included; fixtures and upgrade diffs under `test/fixtures/` compare them.
  The stale track's agents are told to leave those lines, and its reviewers
  to put one back. Look at `git diff -- cybertrain/cli/` yourself after it.
- **The stale track touches more than the notes suggest.** On the first run
  it corrected 26 files, among them `.github/workflows/`, `CONTRIBUTING.md`
  and `script/ci-changes`, mostly pointers to parts of `docs/design.md`
  that had gone ("D34, the status of 2026-11-11", "section 7").
  `check-refs` lists the section citations (`sections`); the rest only a
  reader finds.
- **The citations of `docs/superpowers` are mostly not by path.** Six files
  named the path; fourteen cited its plan and spec ("the plan's Task 10",
  "the design's allowed exceptions"). `check-refs` only finds the path.
- **The gate fails inside the Bash sandbox** with `Operation not permitted`
  under `~/.cache/spin/packages` (three checks: reserved-names,
  client-faults, core-closure). It passes with the sandbox off, in about a
  minute.
- **The sandboxed shell's locale is C.** Ruby then reads files as US-ASCII
  and raises `invalid byte sequence` on these documents. The two scripts set
  `Encoding.default_external` themselves; a one-liner of your own needs
  `ruby -Ku`.
- **Bash cannot write under `.claude/skills/`** in a sandboxed session
  (`chmod`, `ruby -pi` and redirections fail with `Operation not permitted`).
  Edit the skill's files with the Edit tool, and run the scripts through
  `ruby` and `node`, since they have no executable bit.
- **`check-refs` does not check links inside the guides.** They use their own
  heading ids; GitHub's rule reports about 1,800 false breaks there.
  `script/guide-pages --out DIR` is their link check.
- **The installed `spinel` is usually not the pin.** `~/.local/bin/spinel`
  stays on whatever `cybertrain setup` last built. Compare before passing
  `spinelBin`.
- **Use a full clone of matz/spinel**, as above. The agents search its
  history with `git log -S`, and their sandbox may not reach GitHub to fetch
  what a partial clone left out.
