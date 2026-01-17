-- Test the preload libraries check for transparent_dynamic_masking
--
-- The check_anon_shared_preload_libraries_hook function verifies that 'anon'
-- is present in either shared_preload_libraries or session_preload_libraries
-- before allowing anon.transparent_dynamic_masking to be enabled.
--
-- When anon is NOT in the preload libraries, attempting to enable
-- transparent_dynamic_masking will produce a warning and error:
--   WARNING: Anon is not in shared_preload_libraries. 
--            Please add it to enable dynamic masking.
--   ERROR: invalid value for parameter "anon.transparent_dynamic_masking": 1
--

BEGIN;

CREATE EXTENSION IF NOT EXISTS anon;

-- Test 1: Verify that anon is in shared_preload_libraries or session_preload_libraries
-- When anon is properly loaded, we should be able to enable transparent_dynamic_masking
SELECT 'anon' = ANY(string_to_array(current_setting('shared_preload_libraries'), ','))
    OR 'anon' = ANY(string_to_array(current_setting('session_preload_libraries'), ','))
    AS anon_is_preloaded;

-- Test 2: Enable transparent dynamic masking
-- This should succeed without warnings when anon is in preload libraries
SET anon.transparent_dynamic_masking TO true;

-- Test 3: Verify the setting was applied
SHOW anon.transparent_dynamic_masking;

-- Test 4: Disable it again
SET anon.transparent_dynamic_masking TO false;

-- Test 5: Verify it was disabled
SHOW anon.transparent_dynamic_masking;

-- Test 6: Re-enable to ensure toggle works
SET anon.transparent_dynamic_masking TO true;
SHOW anon.transparent_dynamic_masking;

ROLLBACK;

-- Test 7: Verify warning when anon is NOT in preload libraries
-- Create a new database without anon in session_preload_libraries
-- to test the negative case

CREATE DATABASE test_no_anon;

-- Connect to the new database (anon is not in session_preload_libraries here)
\c test_no_anon

-- Try to create the extension first (this should work)
CREATE EXTENSION IF NOT EXISTS anon;

-- Verify anon is NOT in preload libraries for this database
SELECT 'anon' = ANY(string_to_array(current_setting('shared_preload_libraries'), ','))
    OR 'anon' = ANY(string_to_array(current_setting('session_preload_libraries'), ','))
    AS anon_is_preloaded;

-- Now try to enable transparent_dynamic_masking
-- This should produce a WARNING and ERROR (hook returns false, causing validation failure)
SET anon.transparent_dynamic_masking TO true;

-- Verify the setting was NOT applied (should still be off)
SHOW anon.transparent_dynamic_masking;

-- Clean up
\c contrib_regression
DROP DATABASE test_no_anon;
