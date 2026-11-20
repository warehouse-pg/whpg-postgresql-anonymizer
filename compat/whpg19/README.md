# Removed GEQO headers

Newer WHPG 19 installations removed the PostgreSQL GEQO optimizer and its
headers. pgrx-pg-sys 0.19.3 includes these headers in its exhaustive pg19 bindgen
input, although anon and pgrx do not use their declarations.

The Makefile passes this directory with `-idirafter` to bindgen and the C shim
compiler. Real server headers always take precedence (including older WHPG
builds which still provide GEQO). The empty fallback headers supply no types,
functions or constants; using a removed API will still fail compilation.

pgrx-pg-sys feeds bindgen the exhaustive pg19 header list, so any further header
that WHPG removes from the server install fails the build the same way the GEQO
headers did; add an empty shim here.
