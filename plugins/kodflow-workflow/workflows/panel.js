export const meta = {
  name: 'panel',
  description: 'One round of adversarial plan review: every reviewer in parallel, one brief, structured objections with stable IDs',
  whenToUse: 'Called by kodflow-workflow:challenge, once per round',
  phases: [{ title: 'Argue' }],
}

// The brief is that of skills/challenge/debate.md section 2.1, which stays the
// reference: a rule changed there is changed here
// (scripts/tests/test_panel.mjs holds the two together).

const input = typeof args === 'string' ? JSON.parse(args) : args || {}
const {
  plan, scratch, round = 1, order = 'the plan, then the files it names',
  constraints = 'none', decisions = 'none', records = 'none', sources = 'none',
  revision = 'the WORKING TREE as it is on disk', measurements = 'none', probes = 'none',
} = input
const prior = input.prior || []
const reviewers = [].concat(input.reviewers || []).map(r => typeof r === 'string' ? { name: r } : r)
if (!plan || !scratch || !reviewers.length)
  throw new Error('panel needs plan, scratch and reviewers')
if (reviewers.some(r => !r || !r.name))
  throw new Error('panel needs a name for every reviewer')

const LENSES = {
  architect: 'Is the shape right? Boundaries, coupling, what this makes hard later.',
  sceptic: 'What is assumed and unproven? Where does this fail?',
  operator: 'What happens at 3am? Rollback, migration, blast radius, observability.',
}
const SPECIALIST = 'Is this correct in your technology? Idiom, footgun, version reality.'

const TEXT = { type: 'string' }
const TEXTS = { type: 'array', items: TEXT }
const SEVERITY = { enum: ['blocking', 'material', 'minor'] }
const ANSWER = {
  type: 'object',
  required: ['objections', 'prior'],
  properties: {
    objections: {
      type: 'array', maxItems: 8,
      items: {
        type: 'object', additionalProperties: false,
        required: ['severity', 'claim', 'evidence', 'remedy', 'consulted', 'unverified'],
        properties: { severity: SEVERITY, claim: TEXT, evidence: TEXT, remedy: TEXT, consulted: TEXTS, unverified: TEXTS },
      },
    },
    prior: {
      type: 'array',
      items: {
        type: 'object', additionalProperties: false,
        required: ['id', 'verdict', 'reason'],
        properties: {
          id: TEXT, verdict: { enum: ['fixed', 'reopen'] }, reason: TEXT,
          severity: SEVERITY, evidence: TEXT, remedy: TEXT, consulted: TEXTS, unverified: TEXTS,
        },
      },
    },
  },
}

// A list item may be an object ({topic, url, purpose}): its values make the line.
const line = v => v && typeof v === 'object' ? Object.values(v).join(' — ') : String(v)
const text = v => Array.isArray(v) ? v.map(line).join('\n') || 'none' : typeof v === 'string' ? v : JSON.stringify(v)

// `by` is a name, or a list of names or {name, claim}: an objection merged from
// several reviewers keeps each one's own words.
const claimOf = (p, name) => {
  const mine = [].concat(p.by || []).map(b => typeof b === 'string' ? { name: b } : b).find(b => b.name === name)
  return mine ? mine.claim || p.claim : null
}

// The objections a reviewer owes a verdict on
const assigned = r => round < 2 ? [] : prior.filter(p => claimOf(p, r.name) !== null)

const history = r => {
  if (round < 2) return 'This is round 1: "prior" is an empty list.'
  const yours = assigned(r)
  return `Previous round: the plan reviewed last round is ${scratch}/plan-r${round - 1}.md, its triage ${scratch}/triage-r${round - 1}.md.
Judge from these and the prior objections below, never from your memory of earlier rounds.

Prior objections (ID, disposition, claim, remedy, then the rejection proof or the plan location of the fix):
${prior.map(p => `${p.id} [${p.disposition}] ${p.claim} | remedy: ${p.remedy} | ${p.where || 'no location given'}`).join('\n') || 'none'}

Your objections by triage ID:
${yours.map(p => `${p.id}: ${claimOf(p, r.name)}`).join('\n') || 'none: "prior" is an empty list.'}
In "prior", give one verdict per triage ID of yours: is the fix correct, or why is the rejection wrong.
fixed: nothing is left to do on that ID, the fix holds or the rejection stands.
reopen: add severity, evidence (file:line, or the plan line) and remedy; do not raise it again as a new objection.
A verdict whose reason claims how a
technology behaves adds consulted and unverified. These verdicts do not count against the budget below.
- remedy right but mis-scoped: reopen, and say the right scope;
- fix right in one part, wrong in another: reopen, naming the part that fails;
- fix recorded as applied in the triage but absent from the plan text: reopen;
- a new fact on an ID you reopen: in that verdict's reason, not a new objection;
- a defect introduced BY an accepted fix is a reopen of that ID, not a new objection;
- a defect born where a later plan step meets a fix: reopen if that step is the fix of that ID, else a new objection;
- a defect one ID's fix makes in text another ID's remedy owns: reopen the ID whose fix made the change, and name
  the other ID in the reason.`
}

const brief = r => `Plan review mode
Read ${plan} first, whole. Argue against that plan from the ${r.name} lens: ${r.lens || LENSES[r.name] || SPECIALIST}

Constraints this project has already accepted:
${text(constraints)}

Decisions the user made on this plan (settled; an objection to one names a failure the user did not weigh):
${text(decisions)}
Everything else in the plan is the plan's own choice, open to objection.

Project records:
${text(records)}

Reference sources:
${text(sources)}

Scratch directory: ${scratch}/${r.name}
Yours alone, and the only place you may write, and only what your Command scope allows; never write in the
repository, nor read another reviewer's directory. Scratch scripts import the project's dependencies by absolute path.
To test a patch to the code under review, copy the source directory into the scratch directory, symlink node_modules
(or the equivalent) to the repository's, and patch the copy; never install through that link.
The codex-* files beside it are not for you.

Revision: ${text(revision)}
When the working tree differs from HEAD, say which one each file:line cites (path@HEAD or path@worktree).

Reading order: ${text(order)}

Measurements: ${text(measurements)}
A description of the code or of a file in the plan or this brief is a claim: compare each change it proposes with the
current text before objecting.

Measurement: tools outside your Command scope (docker, image tools) are not yours to run; name the exact command that
would settle the claim under unverified. A reviewer with no Command scope runs read-only local commands and writes only
in its scratch directory. A network probe, even of a public endpoint, and a read of a file that holds secrets run only
when the next line lists them; a login never runs.
Also allowed in this run: ${text(probes)}

${history(r)}

Your objections go in your answer, never in a file. At most 8 objections, one claim each, every field filled:
severity (blocking, material or minor), claim, evidence (file:line, or the plan line it contradicts), remedy,
consulted (the sources you checked, one entry per source: a URL, a file read at a revision as path@rev, or a scratch
measurement with its command and result), unverified (what you could not confirm, and what you tried).
A technology objection cites in consulted at least one reference source that substantiates the claim, or an
authoritative outside source that does, naming the topic it settles.
With more than 8, keep the most severe; never shorten a field to fit more. An objection with no concrete failure behind
it is noise: leave it out. If the plan is sound from your lens, return no objection; do not manufacture one.`

phase('Argue')
// A specialist's definition pins its model and effort; a lens has none, so the
// call gives those of a review worker (skills/_shared/model-policy.md).
const answers = await parallel(reviewers.map(r => () => r.agentType
  ? agent(brief(r), { label: r.name, phase: 'Argue', schema: ANSWER, agentType: r.agentType })
  : agent(brief(r), { label: r.name, phase: 'Argue', schema: ANSWER, model: 'opus', effort: 'high' })))

// An ID left without its verdict is a fix nobody checked: the reviewer that owed
// it counts as missing, like one that did not answer.
const silent = reviewers.filter((_, i) => !answers[i]).map(r => r.name)
if (silent.length) log(`did not review: ${silent.join(', ')}`)
const unjudged = reviewers.flatMap((r, i) => {
  if (!answers[i]) return []
  const judged = (answers[i].prior || []).map(v => v.id)
  const ids = assigned(r).map(p => p.id).filter(id => !judged.includes(id))
  return ids.length ? [{ by: r.name, ids }] : []
})
for (const u of unjudged) log(`no verdict from ${u.by} on ${u.ids.join(', ')}`)
const missing = reviewers.map(r => r.name).filter(name => silent.includes(name) || unjudged.some(u => u.by === name))

// The author and the number come last: a reviewer that adds these fields to its
// answer does not replace them.
let n = 0
const each = field => answers.flatMap((a, i) => ((a && a[field]) || []).map(x => ({ ...x, by: reviewers[i].name })))
return {
  round,
  missing,
  unjudged,
  objections: each('objections').map(o => ({ ...o, id: `R${round}-${++n}` })),
  prior: each('prior'),
}
