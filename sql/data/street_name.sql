
-- Street Names
DROP TABLE IF EXISTS anon.street_name;
CREATE TABLE anon.street_name (
  val TEXT NOT NULL,
  locale TEXT NOT NULL DEFAULT 'en_US'
);

GRANT SELECT ON TABLE anon.street_name TO PUBLIC;

COMMENT ON TABLE anon.street_name IS 'Fake street names';

INSERT INTO anon.street_name(val)
    SELECT anon.dummy_street_name()
    FROM generate_series(1,10000);
