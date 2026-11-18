BEGIN;

CREATE EXTENSION anon;

CREATE ROLE staticmask WITH LOGIN;
GRANT USAGE, CREATE ON SCHEMA public TO staticmask;
SET ROLE staticmask;

CREATE TABLE weird_columns (
    id                            INT,
    "my""column"                  TEXT,  -- my"column
    U&"another\000acolumn"        TEXT,  -- newline (U+000A)
    U&"carriage\000dreturn"       TEXT,  -- carriage return
    U&"tab\0009here"              TEXT,  -- tab
    "back\slash"                  TEXT,  -- literal backslash
    U&"double\\backslash"         TEXT,  -- backslash via U& escape
    "select"                      TEXT,  -- reserved word
    "  leading and trailing  "    TEXT,
    "dot.in.name"                 TEXT,
    "semi;colon--not a comment"   TEXT,
    "percent%s %I {0} ${x}"       TEXT,  -- format/template bait
    "single'quote"                TEXT,
    "emoji 🚀"                     TEXT,
    U&"emoji via escape \+01F680" TEXT,
    "日本語"                      TEXT,
    "1starts_with_digit"          TEXT,
    "-"                           TEXT
);

SECURITY LABEL FOR anon ON COLUMN weird_columns."my""column"                  IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns.U&"another\000acolumn"        IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns.U&"carriage\000dreturn"       IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns.U&"tab\0009here"              IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns."back\slash"                  IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns.U&"double\\backslash"         IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns."select"                      IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns."  leading and trailing  "    IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns."dot.in.name"                 IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns."semi;colon--not a comment"   IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns."percent%s %I {0} ${x}"       IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns."single'quote"                IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns."emoji 🚀"                     IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns.U&"emoji via escape \+01F680" IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns."日本語"                      IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns."1starts_with_digit"          IS $$MASKED WITH VALUE 'x'$$;
SECURITY LABEL FOR anon ON COLUMN weird_columns."-"                           IS $$MASKED WITH VALUE 'x'$$;

INSERT INTO weird_columns(id) VALUES (1),(2);

SELECT anon.anonymize_table('weird_columns');

SELECT weird_columns::text = '(1,x,x,x,x,x,x,x,x,x,x,x,x,x,x,x,x,x)'
FROM weird_columns
WHERE id = 1;

ROLLBACK;
