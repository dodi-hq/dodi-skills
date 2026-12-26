# Routing table

`routing-table.json` is **May's approval artifact** for which model does what. It is the only place a model is
named. Change it only by PR, and show May the diff before it merges.

- `routes[tier]` lists the models that may write at a tier, best first. Under a tier, the `none` list is used
  when there is one, else `hard`, else `deferred`.
- `gates["review-early"]` and `gates["review-final"]` list the reviewers for the Capable and Frontier tiers. The
  writer's own vendor is always skipped, and so is a model that is not installed or is at its usage limit.
- `pools`, `availability` and a candidate's `pool` are not read by this plugin's scripts.

`../workflow.json` says which tier each ticket complexity gets, the review round limit, and when a machine is
too busy for another lane.
