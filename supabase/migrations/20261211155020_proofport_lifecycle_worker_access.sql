-- Grant the server-side role access to resolve and invoke the private lifecycle worker.
grant usage on schema proofport_private to service_role;
grant execute on function proofport_private.run_expiry_notification_worker(integer) to service_role;
