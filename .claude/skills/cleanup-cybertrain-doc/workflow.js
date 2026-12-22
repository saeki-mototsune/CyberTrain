export const meta = {
  name: 'cleanup-cybertrain-doc',
  description: 'One track of the CyberTrain documentation clean-up (args.task: superpowers, docs, design, spinel or dangling)',
  whenToUse: 'Launched by the cleanup-cybertrain-doc skill, once per track, the first four tracks together.',
  phases: [
    { title: 'Audit', detail: 'read each document against the code, or each Spinel item against matz/spinel' },
    { title: 'Edit', detail: 'one agent per file or fragment; no two agents share a file' },
    { title: 'Verify', detail: 'a second agent removes what it cannot confirm' },
  ],
}

// ---------------------------------------------------------------------------
// Rules every agent gets. The tracks run at the same time in one working
// tree, so the rules about git and builds are what keeps them apart.
// ---------------------------------------------------------------------------

const SHARED = `
You are one of many agents cleaning up the documentation of CyberTrain (this repository) at the same time, in one working tree.

Rules for working beside the others:
- Edit only the files this task names as yours. Other agents are editing other files right now; a file that changes under you is theirs.
- Run no git command that writes: no add, commit, stash, checkout, restore, reset, rm, mv. Read-only git (log, show, grep, blame, diff) is fine. Delete a file with rm.
- Do not run script/gate, spin, spinel inside the repository, or anything else that writes build/. The session that launched you runs the gate and commits once every track has finished.

Rules for what counts as true:
- The evidence is the code at HEAD: cybertrain/, exe/, script/, test/, examples/, .github/, spin.toml. Another document, a commit message, a comment that only asserts the same thing, or your memory of how such frameworks usually work is not evidence.
- A statement is confirmed only when you opened the code or the test that makes it true. Name that file when you report.
- These rules are about statements on CyberTrain itself, which this repository can settle. A statement about something outside it (how Caddy, kamal-proxy, Docker, a cloud provider, the operating system or another tool behaves, an error message another tool prints, a hardware requirement, a measured time or size) cannot be settled here, and failing to confirm it in this repository is not a reason to change or delete it. Leave it unless the code contradicts it or your task's policy says that kind of text goes.
- When you cannot confirm a statement about CyberTrain, it goes: delete it. A missing sentence costs a reader a search; a wrong one sends them the wrong way. Do not soften an unconfirmed statement with "may", "currently" or "as of" and keep it.

Rules for what you write:
- Say what is true now, in the present tense. No "previously", "was changed to", "no longer", "new", no dates of changes, no account of how the text or the code came to be this way.
- Write in the document's own language and in the manner of the text around your change.
- Keep the document's Markdown conventions, heading levels and link style. Do not reflow paragraphs you do not change.
`

const DESIGN_POLICY = `
What docs/design.md is for after this pass: it describes the framework as it is at HEAD, for someone about to change it. Everything left in it will steer that person and the agents working for them. A past decision, an old reason or a rejected alternative steers them towards the past, so it is removed even when it is accurate history. When in doubt, delete.

A decision entry ("### D<n>. <title>"):
- Its number is an identifier that code comments and other documents cite. Never renumber an entry, never reuse a number, never merge two entries into one number. Keep the heading line; take "(revised ...)", "(withdrawn ...)" and dates out of the title.
- Its body becomes what the framework does now about that subject, each sentence confirmed in the code, and the invariants a change must keep, each with the file that enforces or tests it. A short list or a paragraph; most entries shrink to a fraction of their length.
- Delete from it: "Rejected" alternatives; any "Reason" that argues from how things stood when the decision was made; the record of revisions and withdrawn versions; who decided and when; measurements and benchmark numbers; plans, follow-ups, "later", "for now", "not yet"; pointers to documents that are not in the tree; accounts of other projects.
- A reason stays only as a constraint that holds today and that you confirmed: a rule of spikes/NOTES.md that is not closed, a check in script/, a test. State it as the constraint, one sentence.
- Delete the whole entry, heading included, when it is withdrawn or superseded, when what it describes is not in the code, or when you cannot confirm what it says. Report its number.
- Drop the labels "Decision:", "Reason:", "Rejected:", "Consequences:"; the entry is a description now.

Any other section:
- A "### D<n>." entry is a decision entry wherever it sits, and is judged by the rules above. Some were appended under a later section's heading (D162 and D163 sit under section 14): deleting that section's own text does not delete them.
- A section that is a record of the past or a plan is deleted whole: a historical draft, a spike plan, unverified assumptions, milestones, implementation history, proposed follow-ups, a review's findings. Empty the fragment file (truncate it to zero bytes) and report the section.
- A section that describes the present (context, constraints, goals, principles, request flow, generator inputs and outputs, repository layout, references) is brought up to the code by the same rules: confirm each statement, delete what you cannot confirm, delete what only explains how it came to be. Check a repository layout against ls, and every link target against the tree.
- Text about the document itself (how entries are written, what later sections record) is rewritten to match this policy, or deleted.
- Keep the "## N." section numbers as they are, gaps included.
- A reference to docs/superpowers/ goes: that directory is being deleted.
`

const SPINEL_POLICY = `
docs/spinel-feedback.md is the one record of what the Spinel compiler does that CyberTrain has had to know about. It is being brought up to date against matz/spinel. Its conventions stay:
- An item's identifier (a digit, a letter or letters, or "rule N") never changes and is never reused. spikes/NOTES.md and the programs under spikes/ cite these identifiers. Do not edit anything under spikes/.
- "closed" has the meaning the "Item register" section gives it: one pull request that removes the workaround from the framework, marks the rules in spikes/NOTES.md and sets the row. This pass closes nothing. An item fixed upstream whose workaround is still in the framework is "fixed upstream, workaround still in place", with the pull request or commit, and whether the pin carries it.
- Say how each fact was established: "read" (the fixing commit and its test are in the checkout, nothing was compiled) or "run" (the item's program was compiled with a named build and its output compared with CRuby's). Never write that something passes when it was only read.

What changes:
- The top of the document names the present pin, the matz/spinel commit that was read and the date, and what was run and what was only read. The long account of builds that are no longer the pin goes.
- Each item's status is the researched one you are given. A passage that only narrates what an item did on a build older than the pin goes once the item's status says the same in one line. Keep, for every item that is not closed: what happens, the program that shows it, and what is asked of Spinel.
- A closed item keeps its row in "Item register" and loses its narrative.
- A request to Spinel that upstream has since merged, declined or documented as a limitation is rewritten as that outcome, with the pull request, issue or document.
- Delete what you cannot confirm from the research you are given, the checkout or the code. Do not carry an old status forward on trust.
`

// ---------------------------------------------------------------------------
// Schemas
// ---------------------------------------------------------------------------

const AUDIT = {
  type: 'object',
  properties: {
    wholeFile: { type: 'string', enum: ['keep', 'propose-delete'] },
    wholeFileReason: { type: 'string' },
    findings: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          where: { type: 'string', description: 'heading and a few quoted words that locate the passage' },
          problem: { type: 'string' },
          evidence: { type: 'string', description: 'the file and line that show it' },
          action: { type: 'string', enum: ['update', 'delete'] },
          replacement: { type: 'string', description: 'for update: the corrected statement' },
        },
        required: ['where', 'problem', 'evidence', 'action'],
      },
    },
  },
  required: ['wholeFile', 'findings'],
}

const EDITED = {
  type: 'object',
  properties: {
    filesChanged: { type: 'array', items: { type: 'string' } },
    summary: { type: 'string' },
    evidenceOpened: { type: 'array', items: { type: 'string' }, description: 'the files of code or tests you opened yourself to confirm what you wrote; an empty list means you confirmed nothing' },
    deleted: { type: 'array', items: { type: 'string' }, description: 'sections or passages deleted whole, a few words each' },
    unresolved: { type: 'array', items: { type: 'string' }, description: 'what the launching session must decide or do; say it once, briefly' },
  },
  required: ['filesChanged', 'summary', 'evidenceOpened'],
}

const ITEMS = {
  type: 'object',
  properties: {
    items: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          id: { type: 'string' },
          title: { type: 'string' },
          registerStatus: { type: 'string' },
          rules: { type: 'string' },
        },
        required: ['id', 'title', 'registerStatus'],
      },
    },
  },
  required: ['items'],
}

const RESEARCH = {
  type: 'object',
  properties: {
    items: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          id: { type: 'string' },
          upstream: { type: 'string', enum: ['fixed', 'open', 'declined-or-documented', 'not-a-spinel-behaviour', 'unknown'] },
          upstreamEvidence: { type: 'string', description: 'commit, pull request number, test file or document in the checkout' },
          inPin: { type: 'string', enum: ['yes', 'no', 'n/a', 'unknown'] },
          workaround: { type: 'string', enum: ['in place', 'removed', 'never had one', 'unknown'] },
          workaroundEvidence: { type: 'string' },
          established: { type: 'string', enum: ['read', 'run'] },
          runDetail: { type: 'string' },
          statusLine: { type: 'string', description: 'one sentence for the document' },
        },
        required: ['id', 'upstream', 'upstreamEvidence', 'inPin', 'workaround', 'established', 'statusLine'],
      },
    },
  },
  required: ['items'],
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

const need = (cond, message) => { if (!cond) throw new Error(`cleanup-cybertrain-doc: ${message}`) }

// Who does what. The work goes to a cheaper model and every piece of it
// passes a review by the strongest one before it counts: the review is the
// gate, so the work does not need the reviewer's model to come out right.
//   work      reading a document against the code, rewriting, translating
//   light     mechanical extraction (listing the rows of a table)
//   research  finding where a Spinel item stands in matz/spinel's history
//   review    the gate; it corrects, and redoes the piece when it is past
//             correcting
// The launching session overrides a tier for a whole track with
// args.models ({"work": "opus"}), or one piece with a "model" key on that
// document or fragment in args.docs / args.fragments. SKILL.md says when.
const M = { work: 'sonnet', light: 'haiku', research: 'sonnet', review: 'opus', ...((args && args.models) || {}) }
const workModel = item => (item && item.model) || M.work

const GATE = `
You are the gate for this piece. The work you are checking was done by a smaller, faster model; nothing has reviewed it before you and nothing will after you except a sample read by the session that launched this. Its typical failures: believing the old text instead of the code, keeping a statement because it sounds right, inventing a detail to fill a gap, missing a dependant of something it deleted, and reporting success it did not check. Do not trust its summary.
Correct what is wrong in place. If the piece is past correcting (most of it wrong, the instructions not followed, the file damaged), redo it yourself from the original (git show HEAD:<path>) by the same rules.
Report workQuality honestly: "good" (nothing or trifles to correct), "corrected" (real errors, now fixed) or "redone" (you redid it). The launching session uses it to decide which model does the rest of the work.`

const REVIEWED = {
  type: 'object',
  properties: {
    filesChanged: { type: 'array', items: { type: 'string' } },
    summary: { type: 'string' },
    workQuality: { type: 'string', enum: ['good', 'corrected', 'redone'] },
    corrections: { type: 'array', items: { type: 'string' }, description: 'each real error you corrected, in a few words' },
    deleted: { type: 'array', items: { type: 'string' } },
    unresolved: { type: 'array', items: { type: 'string' } },
  },
  required: ['filesChanged', 'summary', 'workQuality'],
}

// What the reviews said of the work, for the launching session.
const quality = reviews => {
  const seen = reviews.filter(Boolean)
  const count = q => seen.filter(r => r.workQuality === q).length
  return { reviewed: seen.length, good: count('good'), corrected: count('corrected'), redone: count('redone') }
}
const chunk = (list, n) => list.reduce((acc, x, i) => (i % n ? acc[acc.length - 1].push(x) : acc.push([x]), acc), [])
const short = path => path.replace(/^docs\//, '')

// The files that must change with a document (the gate compares them), and
// the sentence that hands them to an agent.
const translationsOf = path => {
  if (path === 'docs/deploy.md') return ['docs/deploy.en.md', 'docs/deploy-kamal.md']
  const m = /^docs\/guide\/([^/]+\.md)$/.exec(path)
  return m && m[1] !== 'README.md' ? ['ja', 'zh', 'ru', 'fr'].map(l => `docs/guide/${l}/${m[1]}`) : []
}
const withTranslations = path => {
  const tr = translationsOf(path)
  if (!tr.length) return `Your file: ${path}, and nothing else.`
  const check = path === 'docs/deploy.md'
    ? 'run script/check-docs-i18n, which must pass'
    : `run script/check-guide-i18n --update-sha ${tr.join(' ')} and then script/check-guide-i18n, which must print nothing for this page`
  return `Your files: ${path} and its translations, which the commit gate compares with it: ${tr.join(', ')}. Every change to ${path} is made in each translation too, in its language, at the same place, with headings, code blocks, tables and link targets kept in step; when they are in step, ${check}.`
}
const collect = (results, key) => results.filter(Boolean).flatMap(r => r[key] || [])

need(args && typeof args === 'object' && args.task, 'pass args: {task: "superpowers" | "docs" | "design" | "spinel" | "dangling", ...}')

// ---------------------------------------------------------------------------
// Track 1: delete docs/superpowers
// ---------------------------------------------------------------------------

if (args.task === 'superpowers') {
  phase('Edit')
  const edited = await agent(`${SHARED}
Your task: remove docs/superpowers/ (design specs and implementation plans of finished work) and every mention of it.

Your files: docs/superpowers/ and every file outside it that names "docs/superpowers", except docs/design.md, which another agent is rewriting (it has been told the directory is going). Find them with: git grep -n "docs/superpowers" -- . ':!docs/superpowers' ':!docs/design.md'

The files that name the path also cite those documents without it ("the plan's Task 10", "the design's allowed exceptions", "Review Focus 3"), and so do their neighbours: read the specs and plans first to learn their vocabulary (task numbers, section titles), then grep the directories of the citing files for it. Those citations are mentions too, and their files are yours.

For each mention:
1. Read the passage of the spec or plan it points at, to learn what fact the comment relied on.
2. Confirm that fact in the code the comment sits beside.
3. Rewrite the comment so it states what a reader of that code needs, with no pointer to the deleted file. If the comment only pointed there and the code says the rest, drop the pointer. If the fact does not hold, delete the claim.
In Ruby files change comments only, keep every line at 120 characters or fewer, and keep the file's number of lines unchanged (tests' snapshots quote line numbers).

Then: rm -r docs/superpowers, and run the git grep again without the ':!docs/superpowers' exclusion to see that only docs/design.md is left.`, { label: 'superpowers', phase: 'Edit', model: M.work, schema: EDITED })

  phase('Verify')
  const verified = await agent(`${SHARED}
Another agent has just deleted docs/superpowers/ and rewritten the comments that cited it. Check its work. Your files: the ones "git status --short" and "git diff" show as changed outside docs/ (comments in cybertrain/ and test/).

For each changed comment: open the code beside it and confirm every statement the new comment makes. Fix or delete what does not hold. Confirm that only comments changed, that no line passes 120 characters, and that each file has the number of lines it has at HEAD (git show HEAD:<path> | wc -l). Confirm docs/superpowers is gone and that git grep -n "docs/superpowers" finds it nowhere but docs/design.md.
${GATE}`, { label: 'superpowers: review', phase: 'Verify', model: M.review, schema: REVIEWED })
  return { task: 'superpowers', models: M, quality: quality([verified]), edited, verified }
}

// ---------------------------------------------------------------------------
// Track 2: every other document under docs/
// ---------------------------------------------------------------------------

if (args.task === 'docs') {
  need(Array.isArray(args.docs) && args.docs.length, 'docs track: pass args.docs, the output of scripts/check-refs --docs')
  const results = await pipeline(
    args.docs,
    doc => agent(`${SHARED}
Your task: audit ${doc.path} against the code. This stage reads only: edit nothing.

Read the whole document. For every statement that can be checked (a command, an option, a file path, a default, a method or class name, an error message, a version, a limit, what happens when, a link) find the code that decides it and compare. Report each statement that is wrong, outdated, or that you could not confirm, with the file and line that show it. Statements you confirmed are not reported.

What is not a finding:
- A statement about software or a service outside this repository, a requirement of the machine, or a figure someone measured, when nothing in the code contradicts it. "Not confirmable from this repository" is not "outdated". (The pinned packages' sources are evidence where they are on this machine: ~/.cache/spin/packages has spinel-http and spinel-mysql.)
- A dated measurement or a record of one run that names its build, machine and date is not outdated by being old. It is a finding only if the document presents it as true of the framework today.
- Style, wording and omissions. This is not a review of what the document should cover.
- docs/guide/upgrading.md describes past releases by design: check that each release's notes match what that release changed (git log, the tags), not that they describe HEAD.

Set wholeFile to "propose-delete" only when the document as a whole records finished work or a plan and says nothing a reader needs about the framework as it is; give the reason. Otherwise "keep".`, { label: `audit ${short(doc.path)}`, phase: 'Audit', model: workModel(doc), schema: AUDIT }),

    (audit, doc) => {
      if (!audit) return { doc: doc.path, failed: 'audit' }
      if (!audit.findings.length) return { doc: doc.path, audit, edited: null }
      const translations = doc.translations.length
        ? `This document has translations that the commit gate compares with it: ${doc.translations.join(', ')}. They are your files too. Make each change in every one of them, in its language, at the same place: headings, code blocks, tables and link targets must stay in step.${doc.path.startsWith('docs/guide/') ? ` When they are in step, run: script/check-guide-i18n --update-sha ${doc.translations.join(' ')}  and then script/check-guide-i18n, which must print no difference for this page.` : ' When they are in step, run script/check-docs-i18n, which must pass.'}`
        : ''
      return agent(`${SHARED}
Your task: correct ${doc.path}. Your files: ${[doc.path, ...doc.translations].join(', ')}.

An audit found the problems below. For each one, open the evidence yourself before you change anything: the audit can be wrong, and "I took the audit's references as given" is not a check. List the files you opened in evidenceOpened. Apply "update" by replacing the statement with what the code does, and "delete" by removing the statement and anything that only made sense beside it. If a finding is wrong, leave the text and say so in unresolved. Delete the file only if you were told to; you were not.

${translations}

Findings:
${JSON.stringify(audit.findings, null, 1)}`, { label: `edit ${short(doc.path)}`, phase: 'Edit', model: workModel(doc), schema: EDITED })
        .then(edited => ({ doc: doc.path, audit, edited }))
    },

    (r, doc) => {
      if (!r || !r.edited) return r
      return agent(`${SHARED}
Your task: check the changes another agent just made to ${doc.path}${doc.translations.length ? ` and its translations (${doc.translations.join(', ')})` : ''}. Those are your files.

Read "git diff -- ${[doc.path, ...doc.translations].join(' ')}" hunk by hunk. For each changed or added statement, open the code and confirm it. A statement you cannot confirm is deleted, not reworded. A deletion is checked the other way: if the removed text was about something outside this repository (another tool, a provider, a machine requirement, a measured figure) and nothing in the code contradicts it, put it back as it was (git show HEAD:<path>), in the translations too. Check that every deletion took its dependants with it: no sentence left that refers to a removed paragraph, no heading left with an empty section, no link to a removed heading. ${doc.translations.length ? 'Check that each translation received the same change at the same place.' : ''}
${GATE}`, { label: `review ${short(doc.path)}`, phase: 'Verify', model: M.review, schema: REVIEWED })
        .then(verified => ({ ...r, verified }))
    },
  )
  const done = results.filter(Boolean)
  return {
    task: 'docs',
    models: M,
    quality: quality(done.map(r => r.verified)),
    redone: done.filter(r => r.verified && r.verified.workQuality === 'redone').map(r => r.doc),
    audited: args.docs.length,
    failed: args.docs.length - done.length + done.filter(r => r.failed).length,
    changed: done.filter(r => r.edited).map(r => ({ doc: r.doc, summary: r.edited.summary, unresolved: [...(r.edited.unresolved || []), ...((r.verified && r.verified.unresolved) || [])] })),
    proposeDelete: done.filter(r => r.audit && r.audit.wholeFile === 'propose-delete').map(r => ({ doc: r.doc, reason: r.audit.wholeFileReason })),
  }
}

// ---------------------------------------------------------------------------
// Track 3: docs/design.md, as fragments
// ---------------------------------------------------------------------------

if (args.task === 'design') {
  need(args.dir && Array.isArray(args.fragments) && args.fragments.length, 'design track: pass args.dir and args.fragments from scripts/fragments split docs/design.md DIR')
  const results = await pipeline(
    args.fragments,
    f => agent(`${SHARED}
${DESIGN_POLICY}
Your task: rewrite one fragment of docs/design.md by the policy above. docs/design.md has been split into fragment files so that each can be rewritten on its own; they are joined back afterwards. Do not open or edit docs/design.md itself.

Your file: ${args.dir}/${f.file}
It is part of section "${f.section}" and runs from "${f.first}" to "${f.last}".

Work through it one entry (or one paragraph) at a time: read it, find the code it is about, decide keep, rewrite or delete, and edit the fragment file. The text is long and dense; most of it is history and argument and goes. Do not summarise an entry from its own words: write what the code does. When you are done, read the fragment once more from the top as someone who has never seen the old text and remove anything that only makes sense with the history.`, { label: `rewrite ${f.file}`, phase: 'Edit', model: workModel(f), schema: EDITED }),

    (edited, f) => {
      if (!edited) return null
      return agent(`${SHARED}
${DESIGN_POLICY}
Your task: check a fragment of docs/design.md that another agent has just rewritten by the policy above. Assume it kept too much and believed the old text.

Your file: ${args.dir}/${f.file}

Take each sentence in turn. Find the code or test that makes it true and note the file. If you cannot, delete the sentence. If a sentence is history, an argument for a choice, a rejected alternative, a plan or a measurement, delete it whatever its truth. If an entry is left with nothing confirmed, delete the entry and its heading and report its number. Confirm that no "### D<n>." heading was renumbered or added: every number in the fragment must be one the original had between "${f.first}" and "${f.last}" (git show HEAD:docs/design.md has the original).
${GATE}`, { label: `review ${f.file}`, phase: 'Verify', model: M.review, schema: REVIEWED })
        .then(verified => ({ fragment: f.file, edited, verified }))
    },
  )
  const done = results.filter(Boolean)
  return {
    task: 'design',
    models: M,
    quality: quality(done.map(r => r.verified)),
    redone: done.filter(r => r.verified && r.verified.workQuality === 'redone').map(r => r.fragment),
    fragments: args.fragments.length,
    failed: args.fragments.filter(f => !done.some(r => r.fragment === f.file)).map(f => f.file),
    deleted: [...new Set([...collect(done.map(r => r.edited), 'deleted'), ...collect(done.map(r => r.verified), 'deleted')])],
    unresolved: [...collect(done.map(r => r.edited), 'unresolved'), ...collect(done.map(r => r.verified), 'unresolved')],
  }
}

// ---------------------------------------------------------------------------
// Track 4: docs/spinel-feedback.md against matz/spinel
// ---------------------------------------------------------------------------

if (args.task === 'spinel') {
  need(args.dir && Array.isArray(args.fragments) && args.fragments.length, 'spinel track: pass args.dir and args.fragments from scripts/fragments split docs/spinel-feedback.md DIR')
  need(args.spinel && args.pin && args.upstream && args.today, 'spinel track: pass args.spinel (a full clone of matz/spinel with the fork\'s tags fetched), args.pin (Cybertrain::SPINEL_TAG), args.upstream (the commit of origin/HEAD, with its date) and args.today')

  const CHECKOUT = `
The Spinel sources: ${args.spinel} is a clone of matz/spinel (origin/HEAD is ${args.upstream}) that also has the tags of the saeki-mototsune fork. The pin, the build CyberTrain is written against, is the tag ${args.pin} (Cybertrain::SPINEL_TAG in cybertrain/version.rb). Read it with git -C ${args.spinel} (log, log -S, log --grep, show, grep, merge-base --is-ancestor <commit> ${args.pin}). Never write in that directory. Pull request numbers are in the merge and squash commit subjects ("(#12345)"). If gh is available and reaches GitHub, gh pr view / gh issue view --repo matz/spinel may add detail; do not depend on it.
${args.spinelBin ? `A build of the pin is at ${args.spinelBin}. You may compile an item's program with it, in a new directory under $TMPDIR and never inside the repository, and compare its output with ruby's. That is the only thing that makes a status "run".` : 'No build of the pin is available: every status you establish is "read".'}
Today is ${args.today}.`

  phase('Audit')
  const register = args.fragments.find(f => /item register/i.test(f.section)) || args.fragments[1]
  const index = await agent(`${SHARED}
Read ${args.dir}/${register.file}, the "Item register" of docs/spinel-feedback.md (a fragment of that document), and return every item in it: its identifier exactly as written, its title, its status as the register gives it, and the rules of spikes/NOTES.md it names. Also read the other fragments' headings (grep -n "^##" ${args.dir}/*.md) and add any item identifier that has a section but no register row. Edit nothing.`, { label: 'index the items', phase: 'Audit', model: M.light, schema: ITEMS })
  need(index && index.items.length, 'spinel track: no items read from the register')
  log(`${index.items.length} items in the register`)

  const researched = (await parallel(chunk(index.items, 6).map((batch, i) => () => agent(`${SHARED}
${CHECKOUT}
Your task: establish where each of these Spinel items stands today. This stage reads only: edit nothing in the repository.

Items: ${JSON.stringify(batch, null, 1)}

For each item:
1. Read what docs/spinel-feedback.md says of it (grep the fragments in ${args.dir} for its identifier, as a whole word) and the program that shows it (spikes/README.md and the READMEs under spikes/rechecks/ name the programs).
2. Upstream: is the behaviour fixed, still there, declined or documented as a limitation on origin/HEAD? Look for the fixing commit and its test (git log -S, --grep, the test/ directory, docs/limitations.md and the other documents there). Give the commit, the pull request number and the test file. "fixed" needs a commit you can name whose test is the item's program or its shape. If you find nothing either way, the answer is "unknown".
3. The pin: is that commit an ancestor of ${args.pin}?
4. The workaround: is it still in CyberTrain? The rules in spikes/NOTES.md say what the framework does because of the item; check the code they name, and whether the rule's last line says "Closed".
5. One sentence for the document, saying what was read or run.
Do not take the old document's word for a status: it was last brought up to date several pins ago.`, { label: `research ${batch[0].id}..${batch[batch.length - 1].id}`, phase: 'Audit', model: M.research, schema: RESEARCH })))).filter(Boolean).flatMap(r => r.items)

  const missing = index.items.map(i => i.id).filter(id => !researched.some(r => r.id === id))
  if (missing.length) log(`not researched (their status must not be changed): ${missing.join(', ')}`)

  const STATUS = `Researched status of every item (${researched.length} of ${index.items.length}). An item not listed here was not researched: leave what the document says of its status as it is.
${JSON.stringify(researched, null, 1)}`

  const results = await pipeline(
    args.fragments,
    f => agent(`${SHARED}
${SPINEL_POLICY}
${CHECKOUT}
Your task: bring one fragment of docs/spinel-feedback.md up to date. The document has been split into fragment files; they are joined back afterwards. Do not open or edit docs/spinel-feedback.md itself.

Your file: ${args.dir}/${f.file} (section "${f.section}", from "${f.first}" to "${f.last}").${f.file.startsWith('000') ? ' This is the top of the document: rewrite its account of the pin and of the builds covered as the policy says.' : ''}

${STATUS}`, { label: `rewrite ${f.file}`, phase: 'Edit', model: workModel(f), schema: EDITED }),

    (edited, f) => {
      if (!edited) return null
      return agent(`${SHARED}
${SPINEL_POLICY}
${CHECKOUT}
Your task: check a fragment of docs/spinel-feedback.md that another agent has just brought up to date. Your file: ${args.dir}/${f.file}

For every statement about Spinel upstream or the pin (fixed, merged, open, declined, a pull request or commit, "in the pin"), confirm it in the checkout yourself; for every statement about what CyberTrain does, confirm it in the code. Correct or delete what does not hold. Check that nothing says "closed" that the original (git show HEAD:docs/spinel-feedback.md) did not, that no item identifier changed, and that each status says whether it was read or run.

${STATUS}
${GATE}`, { label: `review ${f.file}`, phase: 'Verify', model: M.review, schema: REVIEWED })
        .then(verified => ({ fragment: f.file, edited, verified }))
    },
  )
  const done = results.filter(Boolean)
  const failed = args.fragments.filter(f => !done.some(r => r.fragment === f.file)).map(f => f.file)
  const notes = [...collect(done.map(r => r.edited), 'unresolved'), ...collect(done.map(r => r.verified), 'unresolved')]

  // The fragments were rewritten apart, so they do not agree with each
  // other until one reader has gone through the whole document. It is about
  // 300 KB once rewritten, which one agent can hold. Skipped when a fragment
  // failed: joining then would put that fragment's old text back.
  let reconciled = null
  if (!failed.length) {
    reconciled = await agent(`${SHARED}
${SPINEL_POLICY}
${CHECKOUT}
Your task: join the fragments of docs/spinel-feedback.md and make the document agree with itself. Your file from here on: docs/spinel-feedback.md (the fragments are finished with).

First run, from the repository root: ruby .claude/skills/cleanup-cybertrain-doc/scripts/fragments join ${args.dir} docs/spinel-feedback.md
Then read the whole document in order before you edit anything.

${args.fragments.length} agents each rewrote one section from the research table below, and each was reviewed, but none saw another's section. You are not researching Spinel again: the table is the authority for an item's status. Make these agree:
1. An item's status says the same thing, in the same words for the same state, everywhere it is stated: the register, the summary tables, its own section. Correct a citation (a pull request, a commit) everywhere once one place is known to have it wrong.
2. "The pin" means ${args.pin} throughout, as the top of the document says. A passage that means an older build by it names that build, or goes if it only narrates that build.
3. Every reference inside the document to a section, table, column or row points at something that is still there under that name.
4. A build, commit or term that the top of the document no longer defines is explained where it is used, in a few words, or the passage is trimmed.
5. What one section dropped on the assumption that another has it (an item's program, where it was reported) is in that item's own section. If it is nowhere, restore it from git show HEAD:docs/spinel-feedback.md.
6. Nothing is "closed" that HEAD did not call closed, nothing claims a run that the table calls "read", and no identifier changed.

The section agents left the notes below, mostly about other sections. Go through every one; many repeat each other. Notes about stale text outside this document (spikes/NOTES.md, comments in cybertrain/) are not yours to fix: return them in unresolved, each once, with the file and what is stale. Return there too every place outside the document that cites, by name, a section or table of it that is no longer there (grep spikes/ and docs/ for "spinel-feedback"): the launching session mends those.

Notes:
${JSON.stringify(notes, null, 1)}

${STATUS}
${GATE}`, { label: 'join and reconcile', phase: 'Verify', model: M.review, schema: REVIEWED })
  }
  return {
    task: 'spinel',
    models: M,
    joined: Boolean(reconciled),
    reconciled,
    quality: quality(done.map(r => r.verified)),
    redone: done.filter(r => r.verified && r.verified.workQuality === 'redone').map(r => r.fragment),
    items: index.items.length,
    notResearched: missing,
    // Whole rows: the workarounds track reads them from the saved result.
    status: researched,
    failed,
    // Once reconciled, the reconciling agent's list replaces the sections' notes.
    unresolved: reconciled ? (reconciled.unresolved || []) : notes,
  }
}

// ---------------------------------------------------------------------------
// Track 5, after the others: references the clean-up left dangling
// ---------------------------------------------------------------------------

if (args.task === 'dangling') {
  need(Array.isArray(args.refs), 'dangling track: pass args.refs, the "decisions" list of scripts/check-refs --json')
  const byFile = {}
  for (const r of args.refs) (byFile[r.file] = byFile[r.file] || []).push(r)
  const files = Object.keys(byFile).filter(f => f !== 'docs/design.md').sort()
  if (!files.length) return { task: 'dangling', files: 0 }
  phase('Edit')
  const results = await parallel(chunk(files, 8).map((batch, i) => () => agent(`${SHARED}
Your task: docs/design.md has been rewritten and some of its decision entries ("### D<n>.") were deleted. The lines below still cite a deleted entry. Your files: ${batch.join(', ')}. No other agent has them.

For each line: read the code or text around it and decide what the reader of that place needs.
- If the citation was only a pointer ("see docs/design.md D97", "(D97)"), remove the pointer and keep the sentence whole.
- If the comment leaned on the entry for its meaning, say the fact itself in a few words, after confirming it in the code.
- If docs/design.md still describes the subject under another entry, you may cite that entry instead, after reading it.
The deleted entry's old text is in git show HEAD:docs/design.md if you need to know what the pointer meant; it is not evidence for anything.
In Ruby files change comments only, keep every line at 120 characters or fewer, and keep the file's number of lines unchanged (tests' snapshots quote line numbers). In a file under docs/guide/, make the same change in its four translations under docs/guide/{ja,zh,ru,fr}/ and run script/check-guide-i18n --update-sha on them.

Lines:
${JSON.stringify(batch.flatMap(f => byFile[f]), null, 1)}`, { label: `dangling ${i + 1}`, phase: 'Edit', model: M.work, schema: EDITED })
    .then(edited => edited && agent(`${SHARED}
Your task: check the lines another agent just rewrote so that they no longer cite a deleted decision entry of docs/design.md. Your files: ${batch.join(', ')}.

Read "git diff -- ${batch.join(' ')}". For each changed line: confirm in the code beside it whatever the new text states, confirm the sentence still reads whole, and confirm that any entry it now cites exists in docs/design.md and says what the line needs. In Ruby files confirm that only comments changed, that no line passes 120 characters and that the file has the number of lines it has at HEAD. Confirm that none of these lines still cites one of: ${[...new Set(batch.flatMap(f => byFile[f]).flatMap(r => r.ids || []))].join(', ')}.
${GATE}`, { label: `review dangling ${i + 1}`, phase: 'Verify', model: M.review, schema: REVIEWED })
      .then(verified => ({ edited, verified })))))
  const done = results.filter(Boolean)
  return {
    task: 'dangling',
    models: M,
    quality: quality(done.map(r => r.verified)),
    files: files.length,
    failedBatches: results.length - done.length,
    unresolved: [...collect(done.map(r => r.edited), 'unresolved'), ...collect(done.map(r => r.verified), 'unresolved')],
  }
}

// ---------------------------------------------------------------------------
// Track 6, after the documents are committed: stale text the other tracks
// found outside the documents (comments in the code, rules in
// spikes/NOTES.md). Text only: no code changes, no builds, so it runs in
// parallel under the same rules as the first four.
// ---------------------------------------------------------------------------

const STALE = {
  type: 'object',
  properties: {
    files: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          file: { type: 'string' },
          notes: { type: 'array', items: { type: 'string' }, description: 'each distinct stale statement in this file, with what the notes say is true instead' },
        },
        required: ['file', 'notes'],
      },
    },
    notText: { type: 'array', items: { type: 'string' }, description: 'notes that ask for a change of behaviour, not of text; each once' },
  },
  required: ['files', 'notText'],
}

if (args.task === 'stale') {
  need(Array.isArray(args.notes) && args.notes.length, 'stale track: pass args.notes, the paths of the files scripts/result wrote (each track\'s saved result)')
  phase('Audit')
  const sorted = await agent(`${SHARED}
Your task: sort the notes the documentation clean-up left about stale text outside the documents it rewrote. This stage reads only: edit nothing.

Read these files, which hold the tracks' results as JSON: ${args.notes.join(', ')}. The notes are under "unresolved" (at any depth), and in a spinel result also under "reconciled". Most notes are about the documents themselves and are not for you. Collect the ones that say a statement in some other file is stale or wrong: a comment in cybertrain/, exe/, script/ or test/, a rule or a pointer in spikes/NOTES.md or a README under spikes/, a sentence in README.md or CONTRIBUTING.md, a sentence in a document under docs/ that names something another track removed.

Group them by file. A note about a translated guide (docs/guide/ja/, zh/, ru/, fr/) or about docs/deploy.en.md or docs/deploy-kamal.md goes under its source (docs/guide/<name>.md, docs/deploy.md): the source's agent gets the translations with it. One entry per distinct statement, deduplicated (the same note often appears several times in different words). For each, open the file and confirm the statement is there as the note says; drop a note whose statement you cannot find. A note that asks for behaviour to change (remove a workaround, change what a method does, fix a message a check prints) goes to notText, not to a file.`, { label: 'sort the notes', phase: 'Audit', model: M.work, schema: STALE })
  need(sorted, 'stale track: the notes could not be sorted')
  if (!sorted.files.length) return { task: 'stale', files: 0, notText: sorted.notText }

  const results = await pipeline(
    sorted.files,
    f => agent(`${SHARED}
Your task: correct stale text in ${f.file}. ${withTranslations(f.file)}

Other tracks of this clean-up noticed the statements below while checking documents against the code and against matz/spinel. For each one:
1. Find what is true now, yourself: the code beside a comment, the code a rule of spikes/NOTES.md names, and for a statement about what Spinel does, docs/spinel-feedback.md (its "Item register" and the item's section were brought up to date in this clean-up).
2. Correct the text to say that, or delete it when nothing true is left to say.
3. If the record and the code disagree about the framework (a rule marked "Closed" whose workaround is in the code again, a rule describing code that was since rewritten), the code is the evidence: make the record say what the code does. Do not change code to match a record.
You change text only. In a Ruby file that means comments in the source, and not text the program writes out: a line inside a heredoc, a template or a string is output even when it is a comment in the code being generated (the generators' templates in cybertrain/cli/ are full of these, and fixtures and snapshots compare them). Leave such a line as it is and put its note in unresolved. For the comments you do change, keep every line at 120 characters or fewer and keep the file's number of lines unchanged. In spikes/NOTES.md keep each rule's number and its form, and set a rule's last line to "Closed (...)" only if docs/spinel-feedback.md's register row for its item says closed. A note that turns out to need a change of behaviour goes to unresolved.

Statements:
${JSON.stringify(f.notes, null, 1)}`, { label: `correct ${f.file}`, phase: 'Edit', model: workModel(f), schema: EDITED }),

    (edited, f) => edited && agent(`${SHARED}
Your task: check the corrections another agent just made to stale text in ${f.file}. ${withTranslations(f.file)} Text the program writes out is not a comment: if the diff touches a line inside a heredoc, a template or a string (a comment in generated code included), put that line back as it was and report it.

Read "git diff -- ${f.file}". For each changed statement, confirm the new text against the code beside it or the code it names, and for a statement about Spinel against docs/spinel-feedback.md. Confirm nothing but text changed: in a Ruby file only comments, with the line count of HEAD and no line over 120 characters. In spikes/NOTES.md confirm no rule changed its number, and that every "Closed" last line it gained matches a register row that says closed. Statements it was asked to correct:
${JSON.stringify(f.notes, null, 1)}
${GATE}`, { label: `review ${f.file}`, phase: 'Verify', model: M.review, schema: REVIEWED })
      .then(verified => ({ file: f.file, edited, verified })),
  )
  const done = results.filter(Boolean)
  return {
    task: 'stale',
    models: M,
    quality: quality(done.map(r => r.verified)),
    files: sorted.files.length,
    failed: sorted.files.map(f => f.file).filter(f => !done.some(r => r.file === f)),
    notText: sorted.notText,
    unresolved: [...collect(done.map(r => r.edited), 'unresolved'), ...collect(done.map(r => r.verified), 'unresolved')],
  }
}

// ---------------------------------------------------------------------------
// Track 7, last: remove the workarounds whose Spinel behaviour the pin has
// fixed. This one changes code, builds, runs tests and commits, so its
// agents run ONE AT A TIME (CLAUDE.md: writers share the git index and
// build/), on a clean tree, and it needs a build of the pin.
// ---------------------------------------------------------------------------

const SOLO = `
You are working in the CyberTrain repository. You are the only agent writing to this working tree right now; the agents of this workflow run one after another.

Rules:
- The evidence for what the framework does is the code at HEAD and what a program prints when you run it. A document or a comment is a pointer, not evidence.
- The build of Spinel to use is the pin, ${args.spinelBin} (tag ${args.pin}). Check "${args.spinelBin} --version" names that tag before you rely on a result. Compile reduced programs in a new directory under $TMPDIR, never inside the repository.
- CONTRIBUTING.md has how the tests run ("Running the tests"), how a snapshot is regenerated, the conventions CI enforces and the shape of a commit. Run only the test programs that exercise what you touched, with "spin test test/<name>.rb"; the whole suite is CI's.
- If a command fails with "Operation not permitted" under ~/.cache/spin or ~/.cybertrain, the sandbox is in the way: say so in your result and stop. Do not work around it.
`

const CANDIDATES = {
  type: 'object',
  properties: {
    items: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          id: { type: 'string' },
          upstreamEvidence: { type: 'string' },
          workaroundEvidence: { type: 'string' },
        },
        required: ['id'],
      },
    },
  },
  required: ['items'],
}

const REMOVAL = {
  type: 'object',
  properties: {
    outcome: { type: 'string', enum: ['removed', 'still-differs', 'kept-public', 'kept-too-wide', 'not-found', 'failed', 'blocked'] },
    programRun: { type: 'string', description: 'the program, the command, and what it printed beside CRuby' },
    filesChanged: { type: 'array', items: { type: 'string' } },
    tests: { type: 'string', description: 'each test program run and its result' },
    summary: { type: 'string' },
    commit: { type: 'string', description: 'reviewer only: the commit made, or empty' },
  },
  required: ['outcome', 'programRun', 'filesChanged', 'summary'],
}

if (args.task === 'workarounds') {
  need(args.spinelBin && args.pin && args.today, 'workarounds track: pass args.spinelBin (a build of the pin; without one this track cannot run), args.pin and args.today')
  need(args.result || Array.isArray(args.items), 'workarounds track: pass args.result (the spinel track\'s result as saved by scripts/result) or args.items ([{id}])')

  phase('Audit')
  let candidates = args.items
  if (!candidates) {
    const listed = await agent(`Read ${args.result}, the saved result of a workflow, as JSON. Its "status" array has one row per Spinel item. Return every row whose "upstream" is "fixed", whose "inPin" is "yes" and whose "workaround" is "in place": its id exactly as written, its upstreamEvidence and its workaroundEvidence. Change nothing and add nothing. ${args.only ? `Return only these ids, if they qualify: ${JSON.stringify(args.only)}.` : ''}`, { label: 'list the candidates', phase: 'Audit', model: M.light, schema: CANDIDATES })
    need(listed, 'workarounds track: the candidates could not be read')
    candidates = listed.items
  }
  log(`${candidates.length} workarounds to try, one at a time`)

  const outcomes = []
  for (const item of candidates) {
    const worked = await agent(`${SOLO}
Your task: item ${item.id} of docs/spinel-feedback.md is recorded as fixed upstream and carried by the pin, with CyberTrain's workaround still in the framework. Remove that workaround if, and only if, the pin really behaves as Ruby does. Today is ${args.today}.
${item.upstreamEvidence ? `What the research read upstream: ${item.upstreamEvidence}` : ''}
${item.workaroundEvidence ? `Where the research saw the workaround: ${item.workaroundEvidence}` : ''}

Start with "git status --short": the tree must be clean. If it is not, the outcome is "blocked".

1. Prove it. Read the item's section and its register row in docs/spinel-feedback.md, and the rules of spikes/NOTES.md it names. Find the item's program (spikes/README.md and the READMEs under spikes/rechecks/ list them). Compile it with the pin and run it beside ruby. If the output is not CRuby's, the outcome is "still-differs": change no code, but do correct the item's status line in docs/spinel-feedback.md to say it was run on the pin on ${args.today} and still differs, with the output.
2. Find the workaround: every place the framework is written the roundabout way because of this item. The rules say what that way is; grep for citations of the rule numbers and the item. If you find none, the outcome is "not-found".
3. Decide whether it is yours to remove:
   - A form that applications write or see stays: a method or option name, a DSL form, the shape of generated code that applications call, anything docs/guide/ documents as the way to write it. Outcome "kept-public". It became the API when applications started using it.
   - A workaround spread over more than about ten files, or one whose removal changes a subsystem's structure, stays for a person to plan. Outcome "kept-too-wide", with the list of places.
4. Remove it: write the code the plain way, the smallest change that does it. Remove the comments that explained the workaround; do not leave a note that it used to be there.
5. Name the compiled test: a program under test/ that exercises the plain shape as the framework now writes it. If none does, add a case to the nearest test program and regenerate its snapshot as CONTRIBUTING.md says, reading the diff.
6. Run script/gate on the files you changed and every test program that exercises them. All must pass. If something fails and the cause is the removal, undo all of your changes (git checkout -- on the files you edited, rm the files you added) and the outcome is "failed", with the output. A removal that needs a snapshot to change in a way you cannot explain is a failure.
7. Record it, as the "Item register" section of docs/spinel-feedback.md says closing is done: the last line of each of the item's rules in spikes/NOTES.md becomes "Closed (docs/spinel-feedback.md ${item.id}): kept for its number."; the register row becomes closed with the date ${args.today}, the test, and "this change" where the pull request goes; the item's own section says the same. Programs under spikes/ that only this item kept go, with their rows in the READMEs.
Do not commit: the reviewer does. The outcome is "removed".`, { label: `${item.id}: remove`, phase: 'Edit', model: workModel(item), schema: REMOVAL })

    if (!worked || worked.outcome !== 'removed') {
      outcomes.push({ id: item.id, outcome: worked ? worked.outcome : 'no-result', summary: worked ? worked.summary : '', filesChanged: worked ? worked.filesChanged : [] })
      // A dirty tree or a sandbox in the way stops every later item too.
      if (worked && worked.outcome === 'blocked') { log(`${item.id}: blocked, stopping: ${worked.summary}`); break }
      // A status line corrected for "still-differs" is worth keeping; commit it on its own.
      if (worked && worked.outcome === 'still-differs' && worked.filesChanged.length) {
        await agent(`${SOLO}
Item ${item.id} was run on the pin and still differs from CRuby; the agent before you corrected its status in docs/spinel-feedback.md and changed nothing else. Check "git diff": it must touch only docs/spinel-feedback.md and say only that. If so, run script/gate on it and commit it alone, in the shape CONTRIBUTING.md "Commits" gives (subject "docs: spinel-feedback: ${item.id} still differs on ${args.pin}"). If the diff holds anything else, undo that part first (git checkout -- <file>).`, { label: `${item.id}: record`, phase: 'Verify', model: M.review, schema: REMOVAL })
      }
      continue
    }

    const reviewed = await agent(`${SOLO}
Your task: you are the gate on the removal of one Spinel workaround. Item ${item.id} of docs/spinel-feedback.md: another agent, a smaller model, ran the item's program on the pin, removed the workaround from the framework, ran tests and recorded the item as closed. Nothing is committed. Its report:
${JSON.stringify(worked, null, 1)}

Do not trust the report. Check, yourself:
- Compile and run the item's program with the pin beside ruby. It must print CRuby's output.
- Read "git diff" whole. It must contain the removal, the test, and the record (spikes/NOTES.md last lines, the register row and the item's section in docs/spinel-feedback.md), and nothing unrelated. Nothing applications write or see may have changed (compare with docs/guide/).
- Run script/gate on the changed files and each test program that exercises them. Read any snapshot change line by line: it must be explained by the removal.
If it holds, correct what is small, then commit everything as one commit in the shape CONTRIBUTING.md "Commits" gives: a subject naming the area and the item, a body saying which Spinel fix made the workaround unnecessary and which test covers the plain shape. Return the outcome "removed" and the commit's hash in "commit".
If it does not hold and you cannot make it hold with a small correction, undo all of it (git checkout -- . for tracked files, rm the files it added, so that "git status --short" is empty) and return the outcome "failed" with what went wrong. Leave the tree clean either way: the next item starts from it.`, { label: `${item.id}: review and commit`, phase: 'Verify', model: M.review, schema: REMOVAL })
    outcomes.push({ id: item.id, outcome: reviewed ? reviewed.outcome : 'no-review', commit: reviewed ? reviewed.commit : '', summary: reviewed ? reviewed.summary : worked.summary, filesChanged: worked.filesChanged })
    if (reviewed && reviewed.outcome === 'blocked') { log(`${item.id}: blocked, stopping`); break }
  }
  const tally = {}
  for (const o of outcomes) tally[o.outcome] = (tally[o.outcome] || 0) + 1
  return { task: 'workarounds', models: M, tried: outcomes.length, of: candidates.length, tally, outcomes }
}

need(false, `unknown task ${JSON.stringify(args.task)}`)
