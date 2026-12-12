-- @generated role_permissions
-- Generated from ROLE_PERMISSIONS in src/core/account.ts by `npm run db:role-permissions`.
-- Do not edit. Change account.ts, then generate a new migration.

insert into public.roles (role) values
  ('owner'),
  ('admin'),
  ('manager'),
  ('member'),
  ('viewer'),
  ('professional')
on conflict do nothing;

insert into public.permissions (permission) values
  ('view_record'),
  ('view_costs'),
  ('add_records'),
  ('edit_records'),
  ('complete_tasks'),
  ('request_service'),
  ('edit_property'),
  ('manage_members'),
  ('transfer_property'),
  ('delete_property'),
  ('view_benefits'),
  ('view_plan'),
  ('view_billing'),
  ('manage_billing')
on conflict do nothing;

delete from public.role_permissions;

insert into public.role_permissions (role, permission) values
  ('owner', 'view_record'),
  ('owner', 'view_costs'),
  ('owner', 'add_records'),
  ('owner', 'edit_records'),
  ('owner', 'complete_tasks'),
  ('owner', 'request_service'),
  ('owner', 'edit_property'),
  ('owner', 'manage_members'),
  ('owner', 'transfer_property'),
  ('owner', 'delete_property'),
  ('owner', 'view_benefits'),
  ('owner', 'view_plan'),
  ('owner', 'view_billing'),
  ('owner', 'manage_billing'),
  ('admin', 'view_record'),
  ('admin', 'view_costs'),
  ('admin', 'add_records'),
  ('admin', 'edit_records'),
  ('admin', 'complete_tasks'),
  ('admin', 'request_service'),
  ('admin', 'edit_property'),
  ('admin', 'manage_members'),
  ('admin', 'view_benefits'),
  ('admin', 'view_plan'),
  ('manager', 'view_record'),
  ('manager', 'add_records'),
  ('manager', 'edit_records'),
  ('manager', 'complete_tasks'),
  ('manager', 'request_service'),
  ('manager', 'view_benefits'),
  ('member', 'view_record'),
  ('member', 'view_costs'),
  ('member', 'add_records'),
  ('member', 'complete_tasks'),
  ('member', 'view_benefits'),
  ('viewer', 'view_record'),
  ('professional', 'view_record'),
  ('professional', 'add_records');
