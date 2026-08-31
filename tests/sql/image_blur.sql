BEGIN;

CREATE EXTENSION anon CASCADE;

SELECT anon.init();

 CREATE ROLE image_blur WITH LOGIN;
 GRANT EXECUTE ON FUNCTION pg_catalog.pg_read_binary_file (text) TO image_blur;

 CREATE SCHEMA shipping AUTHORIZATION image_blur;

 SET ROLE image_blur;

-- Delivery_address
CREATE TABLE shipping.delivery_address (
  oid SERIAL PRIMARY KEY,
  sensitive_barcode BYTEA,
  image_data BYTEA
);

ALTER TABLE shipping.delivery_address CLUSTER ON delivery_address_pkey;
GRANT SELECT ON TABLE shipping.delivery_address TO PUBLIC;

COMMENT ON TABLE shipping.delivery_address IS 'Fake Adresses with barcode';
COMMENT ON COLUMN shipping.delivery_address.sensitive_barcode IS 'This Barcode represents sensitive data.';

\copy shipping.delivery_address from 'tests/sql/barcode.copy'

SECURITY LABEL FOR anon ON COLUMN shipping.delivery_address.sensitive_barcode
IS 'MASKED WITH FUNCTION anon.image_blur(sensitive_barcode,1.0)';

SECURITY LABEL FOR anon ON COLUMN shipping.delivery_address.image_data
IS 'MASKED WITH FUNCTION anon.image_blur(image_data)';

SELECT anon.anonymize_table('shipping.delivery_address');

ROLLBACK;
