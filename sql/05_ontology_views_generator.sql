-- 05_ontology_views_generator.sql
-- Layer 3: stored procedure that generates abstract VW_ONT_* views from ONT_CLASS
-- and ONT_RELATION_DEF metadata. Re-runnable.

USE DATABASE HCLS_ONTOLOGY_DB;
USE SCHEMA PATIENT360_KG;

CREATE OR REPLACE PROCEDURE SP_GENERATE_ONTOLOGY_VIEWS()
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    v_view_name      STRING;
    v_class_name     STRING;
    v_class_id       STRING;
    v_node_types     STRING;
    v_sql            STRING;
    v_count          NUMBER DEFAULT 0;
    c_classes        CURSOR FOR
        SELECT CLASS_ID, CLASS_NAME
        FROM ONT_CLASS
        WHERE IS_ABSTRACT = TRUE AND STATUS = 'ACTIVE';
    c_relations      CURSOR FOR
        SELECT RELATION_ID, RELATION_NAME, EDGE_TYPE
        FROM ONT_RELATION_DEF
        WHERE STATUS = 'ACTIVE' AND EDGE_TYPE IS NOT NULL;
BEGIN
    -- Generate one VW_ONT_<class> view per abstract class.
    FOR rec IN c_classes DO
        v_class_id := rec.CLASS_ID;
        v_class_name := rec.CLASS_NAME;
        v_view_name := 'VW_ONT_' || UPPER(v_class_name);

        SELECT LISTAGG('''' || NODE_TYPE || '''', ',')
          INTO :v_node_types
        FROM (
            WITH RECURSIVE descendants AS (
                SELECT CLASS_ID, NODE_TYPE, IS_ABSTRACT
                FROM ONT_CLASS
                WHERE CLASS_ID = :v_class_id
                UNION ALL
                SELECT c.CLASS_ID, c.NODE_TYPE, c.IS_ABSTRACT
                FROM ONT_CLASS c
                JOIN descendants d ON c.PARENT_CLASS_ID = d.CLASS_ID
            )
            SELECT DISTINCT NODE_TYPE
            FROM descendants
            WHERE IS_ABSTRACT = FALSE AND NODE_TYPE IS NOT NULL
        );

        IF (:v_node_types IS NULL) THEN
            CONTINUE;
        END IF;

        v_sql := 'CREATE OR REPLACE VIEW ' || v_view_name || ' AS ' ||
                 'SELECT NODE_ID, NODE_TYPE AS SUBTYPE, NAME, PROPERTIES, CREATED_AT ' ||
                 'FROM KG_NODE WHERE NODE_TYPE IN (' || v_node_types || ')';
        EXECUTE IMMEDIATE :v_sql;
        v_count := v_count + 1;
    END FOR;

    -- Generate one VW_ONT_<relation> view per relation that maps to an EDGE_TYPE.
    FOR rrec IN c_relations DO
        v_view_name := 'VW_ONT_' || UPPER(rrec.RELATION_NAME);
        v_sql := 'CREATE OR REPLACE VIEW ' || v_view_name || ' AS ' ||
                 'SELECT EDGE_ID, EDGE_TYPE AS SUBTYPE, SRC_ID, DST_ID, ' ||
                 '       PROPERTIES, START_DATE, END_DATE ' ||
                 'FROM KG_EDGE WHERE EDGE_TYPE = ''' || rrec.EDGE_TYPE || '''';
        EXECUTE IMMEDIATE :v_sql;
        v_count := v_count + 1;
    END FOR;

    RETURN 'Generated ' || v_count || ' ontology views.';
END;
$$;
