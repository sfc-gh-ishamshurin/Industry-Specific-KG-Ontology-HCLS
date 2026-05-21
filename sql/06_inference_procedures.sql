-- 06_inference_procedures.sql
-- Layer 3 helper: materialize REL_RESOLVED with concrete edges, their inverses,
-- and abstract->concrete class resolutions. Idempotent (truncates on each run).

USE DATABASE HCLS_ONTOLOGY_DB;
USE SCHEMA PATIENT360_KG;

CREATE OR REPLACE PROCEDURE SP_RUN_ONTOLOGY_INFERENCE()
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    v_rows NUMBER;
BEGIN
    TRUNCATE TABLE REL_RESOLVED;

    INSERT INTO REL_RESOLVED (RELATION_ID, SRC_ID, DST_ID, SRC_CLASS, DST_CLASS, PROPERTIES, INFERRED)
    SELECT
        rd.RELATION_ID,
        e.SRC_ID,
        e.DST_ID,
        sc.CLASS_NAME       AS SRC_CLASS,
        dc.CLASS_NAME       AS DST_CLASS,
        e.PROPERTIES,
        FALSE               AS INFERRED
    FROM KG_EDGE e
    JOIN ONT_RELATION_DEF rd
      ON e.EDGE_TYPE = rd.EDGE_TYPE
    JOIN KG_NODE sn ON e.SRC_ID = sn.NODE_ID
    JOIN KG_NODE dn ON e.DST_ID = dn.NODE_ID
    JOIN ONT_CLASS sc ON sn.NODE_TYPE = sc.NODE_TYPE
    JOIN ONT_CLASS dc ON dn.NODE_TYPE = dc.NODE_TYPE
    WHERE rd.STATUS = 'ACTIVE';

    INSERT INTO REL_RESOLVED (RELATION_ID, SRC_ID, DST_ID, SRC_CLASS, DST_CLASS, PROPERTIES, INFERRED)
    SELECT
        rd.INVERSE_RELATION_ID  AS RELATION_ID,
        r.DST_ID                AS SRC_ID,
        r.SRC_ID                AS DST_ID,
        r.DST_CLASS             AS SRC_CLASS,
        r.SRC_CLASS             AS DST_CLASS,
        r.PROPERTIES,
        TRUE                    AS INFERRED
    FROM REL_RESOLVED r
    JOIN ONT_RELATION_DEF rd ON r.RELATION_ID = rd.RELATION_ID
    WHERE rd.INVERSE_RELATION_ID IS NOT NULL
      AND r.INFERRED = FALSE;

    SELECT COUNT(*) INTO :v_rows FROM REL_RESOLVED;
    RETURN 'Inference complete. REL_RESOLVED rows: ' || :v_rows;
END;
$$;
