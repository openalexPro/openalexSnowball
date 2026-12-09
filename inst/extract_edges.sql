--
-- nodes table or view
-- CREATE VIEW nodes AS SELECT * FROM read_parquet('FOLDER/**/*.parquet');
-- NEEDS TO BE IN THE DATABASE ALREADY, as does the macro osb_id_key()
-- (created by pro_snowball_extract_edges()). All ids are compared and written as the ID key,
-- so URL ids (standard 0.1) and bare ids (0.2) link and edges carry bare ids.
--
CREATE OR REPLACE VIEW keypaper AS
SELECT *
FROM nodes
WHERE snowball_is_keypaper;   -- not relation = 'keypaper': `relation` is the
                              -- precedence winner and would silently break if
                              -- that ordering ever changed; the flag cannot.
--
-- all edges, even outgoing ones
--
CREATE OR REPLACE  VIEW edges_basic AS
SELECT DISTINCT *
FROM (
        SELECT osb_id_key(f) as 'from',
            osb_id_key(t) as 'to'
        FROM (
                SELECT id AS f,
                    UNLIST(referenced_works) AS t
                FROM nodes
            )
    );
--
-- Create edges view including edge_type
--
-- The four joins test membership only -- nothing but `id` is read from them,
-- and the CASE below only asks whether the match was NULL. Projecting to
-- `id` keeps the four hash-join build sides narrow instead of carrying the
-- whole ~51-column node row four times over.
--
CREATE OR REPLACE VIEW edges AS
SELECT edges_basic.*,
    CASE
        WHEN (
            kpfrom.id IS NOT NULL
            OR kpto.id IS NOT NULL
        )
        AND nfrom.id IS NOT NULL
        AND nto.id IS NOT NULL THEN 'core'
        WHEN nfrom.id IS NOT NULL
        AND nto.id IS NOT NULL THEN 'extended'
        ELSE 'outside'
    END AS edge_type
FROM edges_basic
    LEFT JOIN (SELECT osb_id_key(id) AS id FROM keypaper) AS kpfrom ON edges_basic.from = kpfrom.id
    LEFT JOIN (SELECT osb_id_key(id) AS id FROM keypaper) AS kpto ON edges_basic.to = kpto.id
    LEFT JOIN (SELECT osb_id_key(id) AS id FROM nodes) AS nfrom ON edges_basic.from = nfrom.id
    LEFT JOIN (SELECT osb_id_key(id) AS id FROM nodes) AS nto ON edges_basic.to = nto.id
