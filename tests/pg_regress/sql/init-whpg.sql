ALTER DATABASE contrib_regression SET session_preload_libraries = 'anon';
ALTER DATABASE contrib_regression SET anon.masking_policies = 'devtests,analytics,impexp';
ALTER DATABASE contrib_regression SET client_min_messages = 'warning';
