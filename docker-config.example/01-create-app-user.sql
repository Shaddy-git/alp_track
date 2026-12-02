-- Исполняется только при первом запуске на ПУСТОМ volume.
-- Пароль должен совпадать с паролем appuser в app.env.
CREATE ROLE appuser LOGIN PASSWORD 'REPLACE_WITH_APP_PASSWORD';
GRANT CONNECT ON DATABASE appdb TO appuser;
ALTER SCHEMA public OWNER TO appuser;
GRANT ALL ON SCHEMA public TO appuser;
