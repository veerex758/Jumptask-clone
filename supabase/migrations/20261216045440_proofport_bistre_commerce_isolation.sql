DO $$
DECLARE
  commerce_row_count bigint := 0;
  current_count bigint;
  commerce_table text;
BEGIN
  FOREACH commerce_table IN ARRAY ARRAY[
    'commerce_audit_logs',
    'commerce_customers',
    'commerce_inventory_adjustments',
    'commerce_inventory_levels',
    'commerce_inventory_locations',
    'commerce_order_addresses',
    'commerce_order_items',
    'commerce_orders',
    'commerce_payment_attempts',
    'commerce_payment_webhook_events',
    'commerce_product_variants',
    'commerce_products',
    'commerce_sales_channels',
    'commerce_stores',
    'commerce_workspace_members',
    'commerce_workspaces'
  ] LOOP
    -- The source migration also runs in isolated ProofPort-only databases,
    -- where the Commerce tables were never created. Count only tables that
    -- actually exist; the live Bistre database was separately audited and
    -- contained all 16 empty Commerce tables before this migration ran.
    IF to_regclass(format('public.%I', commerce_table)) IS NOT NULL THEN
      EXECUTE format('SELECT count(*) FROM public.%I', commerce_table)
        INTO current_count;
      commerce_row_count := commerce_row_count + current_count;
    END IF;
  END LOOP;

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
      AND left(table_name, 9) = 'commerce_'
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
      AND left(p.proname, 9) = 'commerce_'
  ) THEN
    RAISE EXCEPTION 'Commerce RPCs remain in the ProofPort Bistre project';
  END IF;
END;
$$;
