---
name: pickup-ticket
description: Use when a child ticket is ready to implement and needs a child branch and worktree created from the epic branch
model: haiku
---

# Pickup Ticket

Create the child ticket branch and worktree from the epic branch. This skill is the implementation pickup gate; it must refuse tickets missing readiness labels.

## Contract

| Trigger | Inputs | Outputs | Durable writes | Allowed delegation | Failure states |
| --- | --- | --- | --- | --- | --- |
| child has `ready-to-implement` | ticket id, epic branch/worktree, repo path, clean spec, clean plan | child branch and child worktree based on epic branch | ticket comment with child branch/worktree | none by default | stale epic branch, branch conflict, dirty worktree, missing readiness labels |

## Inputs

- ticket id
- repo path
- epic branch and worktree
- clean spec artifact
- clean plan artifact
- `spec-ready` and `ready-to-implement` labels

## Process

The pickup is one call: `"${CLAUDE_PLUGIN_ROOT}/scripts/pickup-child.sh" <ticket> --repo <abs> --epic-branch <b> --branch <name> --run <session-run-id> [--worktree <abs>]`. It holds the readiness check (`dispatch-eligible.sh`), the fetched epic tip, the branch-name rule (`--branch` is the PM system's suggested name, so its GitHub integration attaches PR state to the ticket), the sibling worktree outside the repository, the reuse and refusal rules for an existing branch, and the dispatch manifest's `init`; it never pushes, opens a PR or merges. Record its `branch=`, `worktree=` (absolute: the manifest anchors to it), `base=`, `manifest=`, `reused=` and `other-branch=` lines before implementation starts.

## Evidence

- Record ticket id, epic branch, child branch, child worktree (absolute path), spec artifact, and plan artifact.
- Record `pickup-child.sh`'s answer (its `base=` is the epic branch sync evidence).

## Stop Conditions

- Stop on `pickup-child.sh` exit 1 (each `reason=` line, nothing written — a `branch-has-work` or `worktree-dirty` refusal is judged, never cleaned) or exit 2.
- Stop if spec or plan artifacts are missing or not clean.
- Stop at `ready-for-child-pr` only after local implementation, review, tests, and verification (incl. repo-local checks) complete.
