-- Исполняется только на ПУСТОМ test_postgres_data.
CREATE ROLE appuser LOGIN PASSWORD 'REPLACE_WITH_TEST_APP_PASSWORD';
GRANT CONNECT ON DATABASE alptrack_test TO appuser;
ALTER SCHEMA public OWNER TO appuser;
GRANT ALL ON SCHEMA public TO appuser;
