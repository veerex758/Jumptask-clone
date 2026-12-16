-- ProofPort Bistre isolation: remove Commerce-only objects from the ProofPort project.
-- Scope was verified before application:
--   * all 16 public commerce_* tables contain zero rows;
--   * commerce_private contains only Commerce helper routines and an empty rate-limit table;
--   * no non-Commerce foreign keys, shared-table policies, triggers, cron jobs, or realtime publication entries depend on these objects;
--   * the Commerce Vercel project points to its separate active Commerce Supabase project.
-- Historical supabase_migrations rows are intentionally retained as immutable audit history.

DO $$
DECLARE
  commerce_row_count bigint;
BEGIN
  SELECT
    (SELECT count(*) FROM public.commerce_audit_logs) +
    (SELECT count(*) FROM public.commerce_customers) +
    (SELECT count(*) FROM public.commerce_inventory_adjustments) +
    (SELECT count(*) FROM public.commerce_inventory_levels) +
    (SELECT count(*) FROM public.commerce_inventory_locations) +
    (SELECT count(*) FROM public.commerce_order_addresses) +
    (SELECT count(*) FROM public.commerce_order_items) +
    (SELECT count(*) FROM public.commerce_orders) +
    (SELECT count(*) FROM public.commerce_payment_attempts) +
    (SELECT count(*) FROM public.commerce_payment_webhook_events) +
    (SELECT count(*) FROM public.commerce_product_variants) +
    (SELECT count(*) FROM public.commerce_products) +
    (SELECT count(*) FROM public.commerce_sales_channels) +
    (SELECT count(*) FROM public.commerce_stores) +
    (SELECT count(*) FROM public.commerce_workspace_members) +
    (SELECT count(*) FROM public.commerce_workspaces)
  INTO commerce_row_count;

  IF commerce_row_count <> 0 THEN
    RAISE EXCEPTION
      'Refusing ProofPort Bistre isolation: Commerce tables contain % rows',
      commerce_row_count;
  END IF;
END;
$$;

-- Remove Commerce's public API wrappers after all dependent Commerce tables.
DROP TABLE IF EXISTS
  public.commerce_audit_logs,
  public.commerce_customers,
  public.commerce_inventory_adjustments,
  public.commerce_inventory_levels,
  public.commerce_inventory_locations,
  public.commerce_order_addresses,
  public.commerce_order_items,
  public.commerce_orders,
  public.commerce_payment_attempts,
  public.commerce_payment_webhook_events,
  public.commerce_product_variants,
  public.commerce_products,
  public.commerce_sales_channels,
  public.commerce_stores,
  public.commerce_workspace_members,
  public.commerce_workspaces
CASCADE;

DROP FUNCTION IF EXISTS public.adjust_commerce_inventory(uuid, uuid, uuid, integer, text);
DROP FUNCTION IF EXISTS public.attach_commerce_payment_reference(uuid, uuid, text, text);
DROP FUNCTION IF EXISTS public.attach_guest_commerce_delivery_address(uuid, text, jsonb);
DROP FUNCTION IF EXISTS public.create_commerce_payment_retry(uuid, uuid, text);
DROP FUNCTION IF EXISTS public.create_commerce_product(uuid, text, text, text, bigint, integer, uuid);
DROP FUNCTION IF EXISTS public.create_commerce_workspace(text, text, text);
DROP FUNCTION IF EXISTS public.create_guest_commerce_order(text, text, text, text, text, jsonb, text, text, text, text);
DROP FUNCTION IF EXISTS public.create_guest_commerce_payment_retry(text, text, text, text);
DROP FUNCTION IF EXISTS public.fail_commerce_payment_initialization(uuid, uuid, text);
DROP FUNCTION IF EXISTS public.fail_guest_commerce_payment_initialization(uuid);
DROP FUNCTION IF EXISTS public.get_commerce_storefront(text, text);
DROP FUNCTION IF EXISTS public.get_guest_commerce_order_status(text);
DROP FUNCTION IF EXISTS public.place_commerce_order(uuid, uuid, uuid, uuid, uuid, integer, text, text);
DROP FUNCTION IF EXISTS public.process_commerce_payment_webhook(text, text, text, text, bigint, character, text);
DROP FUNCTION IF EXISTS public.set_commerce_store_publication(uuid, uuid, boolean);
DROP FUNCTION IF EXISTS public.update_commerce_order_status(uuid, uuid, text);

-- This private schema contains only Commerce helper functions and its
-- guest_checkout_rate_limits table; CASCADE removes those objects together.
DROP SCHEMA IF EXISTS commerce_private CASCADE;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM information_schema.tables
    WHERE table_schema = 'public'
      AND table_type = 'BASE TABLE'
      AND table_name LIKE 'commerce\_%' ESCAPE '\\'
  ) THEN
    RAISE EXCEPTION 'Commerce tables remain in the ProofPort Bistre project';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_namespace WHERE nspname = 'commerce_private'
  ) THEN
    RAISE EXCEPTION 'commerce_private schema remains in the ProofPort Bistre project';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname LIKE 'commerce\_%' ESCAPE '\\'
  ) THEN
    RAISE EXCEPTION 'Commerce RPCs remain in the ProofPort Bistre project';
  END IF;
END;
$$;
