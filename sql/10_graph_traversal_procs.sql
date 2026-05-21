-- 10_graph_traversal_procs.sql
-- Layer 5 (graph analytics): pure-SQL traversal procedures that the Streamlit
-- app + Cortex Agent can call. Implemented with recursive CTEs so we don't need
-- SPCS / NetworkX for this demo.

USE DATABASE HCLS_ONTOLOGY_DB;
USE SCHEMA PATIENT360_KG;

CREATE OR REPLACE PROCEDURE SP_GET_PATIENT_SUBGRAPH(PATIENT_ID STRING, MAX_HOPS INT)
RETURNS TABLE (
    HOP        NUMBER,
    EDGE_ID    STRING,
    EDGE_TYPE  STRING,
    SRC_ID     STRING,
    DST_ID     STRING,
    START_DATE DATE
)
LANGUAGE SQL
AS
$$
DECLARE
    res RESULTSET;
BEGIN
    res := (
        WITH RECURSIVE walk (HOP, EDGE_ID, EDGE_TYPE, SRC_ID, DST_ID, START_DATE) AS (
            SELECT 1, e.EDGE_ID, e.EDGE_TYPE, e.SRC_ID, e.DST_ID, e.START_DATE
            FROM KG_EDGE e
            WHERE e.SRC_ID = :PATIENT_ID

            UNION

            SELECT 1, e.EDGE_ID, e.EDGE_TYPE, e.SRC_ID, e.DST_ID, e.START_DATE
            FROM KG_EDGE e
            WHERE e.DST_ID = :PATIENT_ID

            UNION ALL

            SELECT w.HOP + 1, e.EDGE_ID, e.EDGE_TYPE, e.SRC_ID, e.DST_ID, e.START_DATE
            FROM walk w
            JOIN KG_EDGE e
              ON e.SRC_ID = w.DST_ID OR e.DST_ID = w.DST_ID
                 OR e.SRC_ID = w.SRC_ID OR e.DST_ID = w.SRC_ID
            WHERE w.HOP < :MAX_HOPS
        )
        SELECT DISTINCT HOP, EDGE_ID, EDGE_TYPE, SRC_ID, DST_ID, START_DATE
        FROM walk
        ORDER BY HOP, EDGE_TYPE
    );
    RETURN TABLE(res);
END;
$$;

CREATE OR REPLACE PROCEDURE SP_FIND_SHORTEST_PATH(SRC_ID STRING, DST_ID STRING, MAX_DEPTH INT)
RETURNS TABLE (
    HOP_NO    NUMBER,
    EDGE_ID   STRING,
    EDGE_TYPE STRING,
    FROM_ID   STRING,
    TO_ID     STRING
)
LANGUAGE SQL
AS
$$
DECLARE
    res RESULTSET;
BEGIN
    res := (
        WITH undirected AS (
            SELECT EDGE_ID, EDGE_TYPE, SRC_ID AS FROM_ID, DST_ID AS TO_ID FROM KG_EDGE
            UNION ALL
            SELECT EDGE_ID, EDGE_TYPE, DST_ID AS FROM_ID, SRC_ID AS TO_ID FROM KG_EDGE
        ),
        bfs (DEPTH, FROM_ID, TO_ID, EDGE_ID, EDGE_TYPE, PATH) AS (
            SELECT 1, FROM_ID, TO_ID, EDGE_ID, EDGE_TYPE,
                   ARRAY_CONSTRUCT(FROM_ID, TO_ID)
            FROM undirected
            WHERE FROM_ID = :SRC_ID

            UNION ALL

            SELECT b.DEPTH + 1, u.FROM_ID, u.TO_ID, u.EDGE_ID, u.EDGE_TYPE,
                   ARRAY_APPEND(b.PATH, u.TO_ID)
            FROM bfs b
            JOIN undirected u ON u.FROM_ID = b.TO_ID
            WHERE b.DEPTH < :MAX_DEPTH
              AND NOT ARRAY_CONTAINS(u.TO_ID::VARIANT, b.PATH)
              AND b.TO_ID <> :DST_ID
        ),
        candidates AS (
            SELECT *
            FROM bfs
            WHERE TO_ID = :DST_ID
            ORDER BY DEPTH
            LIMIT 1
        ),
        path_unfold AS (
            SELECT
                ROW_NUMBER() OVER (ORDER BY i.SEQ) AS HOP_NO,
                p.PATH[i.SEQ - 1]::STRING         AS FROM_ID,
                p.PATH[i.SEQ]::STRING             AS TO_ID
            FROM candidates p,
                 LATERAL (
                     SELECT SEQ8() + 1 AS SEQ
                     FROM TABLE(GENERATOR(ROWCOUNT => 50))
                 ) i
            WHERE i.SEQ < ARRAY_SIZE(p.PATH)
        )
        SELECT
            pu.HOP_NO,
            u.EDGE_ID,
            u.EDGE_TYPE,
            pu.FROM_ID,
            pu.TO_ID
        FROM path_unfold pu
        JOIN undirected u
          ON u.FROM_ID = pu.FROM_ID AND u.TO_ID = pu.TO_ID
        QUALIFY ROW_NUMBER() OVER (PARTITION BY pu.HOP_NO ORDER BY u.EDGE_ID) = 1
        ORDER BY pu.HOP_NO
    );
    RETURN TABLE(res);
END;
$$;
