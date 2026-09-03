Two things that don't transfer 1:1 — flagging before anyone copies this pattern blindly

A. save_availability/2's "delete all future, then bulk reinsert" strategy is wrong for addresses.

elixir
Repo.delete_all(from a in Availability, where: a.user_id == ^user_id and a.date >= ^today)
...
Repo.insert_all(Availability, rows, on_conflict: :replace_all, conflict_target: [...])

This works for availability because the whole concept is "here is my complete schedule going forward, replace it." Addresses are the opposite — a user adding one new address must not delete their other saved addresses. Address operations need real CRUD: create/2, update/3, delete/2, list_for_user/1, each touching one row, not a batch-replace-all. Worth calling this out explicitly to the dev so nobody mirrors the delete-then-reinsert pattern out of habit.


========
find the schedule delivery when theres no date or tiem available it curretnly shows 

Schedule selection interface goes here.

but it shoudl say : No delivery windows available right now. Please check back later.

========
========
========
========
========
========
========
========
========
========
========