# Issue tracker: Drupal.org and local Markdown

Use the tracker that owns the work:

- For changes to a Drupal module, use that module's public Drupal.org issue
  queue or GitLab work items if the project has migrated. Check for an existing
  issue first. Read the project's issue-maintenance skill and the `drupalorg-cli`
  skill; pass `--format=llm` to CLI read commands.
- For work specific to this playground repository, keep a Markdown issue under
  `.scratch/<feature>/`. Do not create GitHub Issues for this repository.

For selected public module issues, follow the existing local note convention
under `.agents/<project>-issue-maintenance/`: update the issue note first, then
its index. Link the note to the public issue or work item. These notes do not
replace the public issue.

For local work, use a descriptive Markdown filename and record the problem,
scope, triage role, current state, next action, and relevant links. Search
`.scratch/` before creating a duplicate. A request to "publish to the issue
tracker" means creating or updating the appropriate public issue for module
work, or a local Markdown issue for playground-only work.

For module issues, record the public issue status, work lane, target branch,
MR state, and CI result in the local note when relevant. On migrated projects,
check the project's actual scoped state labels and the MR's Draft/Ready state,
approvals, and pipeline. Do not infer review readiness from a local triage role.

Before creating or updating a public issue, comment, label, status, or MR, show
the exact draft or proposed change for maintainer review. AI-authored tickets
and comments must begin with `AI-assisted by Codex`. Follow the relevant
module issue-maintenance skill's approval gates.

Pull requests and merge requests are not a separate triage request surface.
