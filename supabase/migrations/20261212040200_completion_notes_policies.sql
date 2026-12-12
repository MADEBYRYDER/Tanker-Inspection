-- completion_notes had two read policies (its "for all" write policy also
-- covered select). Split the write policy so reading has exactly one rule.
-- Same access as before.

drop policy "completion_notes: write with complete_tasks, this tenure" on public.completion_notes;

create policy "completion_notes: add with complete_tasks, this tenure" on public.completion_notes
  for insert to authenticated
  with check (app.can(home_id, 'complete_tasks') and tenure = app.current_tenure(home_id));
create policy "completion_notes: edit with complete_tasks, this tenure" on public.completion_notes
  for update to authenticated
  using (app.can(home_id, 'complete_tasks') and tenure = app.current_tenure(home_id))
  with check (app.can(home_id, 'complete_tasks') and tenure = app.current_tenure(home_id));
create policy "completion_notes: remove with complete_tasks, this tenure" on public.completion_notes
  for delete to authenticated
  using (app.can(home_id, 'complete_tasks') and tenure = app.current_tenure(home_id));
