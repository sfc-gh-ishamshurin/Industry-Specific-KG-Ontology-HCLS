-- 07_abstract_views.sql
-- Pre-built abstract ontology views. These mirror what SP_GENERATE_ONTOLOGY_VIEWS()
-- creates from metadata, and are a static fallback so the rest of the demo works
-- even if the generator procedure has not been run yet.

USE DATABASE HCLS_ONTOLOGY_DB;
USE SCHEMA PATIENT360_KG;

-- Abstract: Person = Patient ∪ Provider
CREATE OR REPLACE VIEW VW_ONT_PERSON AS
SELECT
    NODE_ID,
    NODE_TYPE                    AS SUBTYPE,
    NAME,
    PROPERTIES,
    CREATED_AT
FROM KG_NODE
WHERE NODE_TYPE IN ('PATIENT', 'PROVIDER');

-- Abstract: ClinicalEvent = Encounter ∪ Diagnosis ∪ Procedure ∪ LabResult
CREATE OR REPLACE VIEW VW_ONT_CLINICAL_EVENT AS
SELECT
    NODE_ID,
    NODE_TYPE                    AS SUBTYPE,
    NAME,
    PROPERTIES,
    COALESCE(
        PROPERTIES:start_date::DATE,
        PROPERTIES:diagnosis_date::DATE,
        PROPERTIES:procedure_date::DATE,
        PROPERTIES:result_date::DATE
    )                            AS EVENT_DATE,
    CREATED_AT
FROM KG_NODE
WHERE NODE_TYPE IN ('ENCOUNTER', 'DIAGNOSIS', 'PROCEDURE', 'LAB_RESULT');

-- Abstract: Therapeutic = Medication (extension point for future Devices, Therapies)
CREATE OR REPLACE VIEW VW_ONT_THERAPEUTIC AS
SELECT
    NODE_ID,
    NODE_TYPE                    AS SUBTYPE,
    NAME,
    PROPERTIES,
    CREATED_AT
FROM KG_NODE
WHERE NODE_TYPE IN ('MEDICATION');

-- Abstract: Organization (one concrete subtype now; abstract anchor for hospitals,
-- payers, clinics later)
CREATE OR REPLACE VIEW VW_ONT_ORGANIZATION AS
SELECT
    NODE_ID,
    NODE_TYPE                    AS SUBTYPE,
    NAME,
    PROPERTIES,
    CREATED_AT
FROM KG_NODE
WHERE NODE_TYPE IN ('ORGANIZATION');

-- Abstract relationship: any "Person involved in ClinicalEvent"
-- HAS_ENCOUNTER (Patient->Encounter) + ATTENDED_BY (Encounter->Provider)
CREATE OR REPLACE VIEW VW_ONT_INVOLVES AS
SELECT
    EDGE_ID,
    EDGE_TYPE   AS SUBTYPE,
    SRC_ID,
    DST_ID,
    PROPERTIES,
    START_DATE,
    END_DATE
FROM KG_EDGE
WHERE EDGE_TYPE IN ('HAS_ENCOUNTER', 'ATTENDED_BY', 'PRESCRIBED', 'PRIMARY_CARE_OF');

-- Abstract relationship: any affiliation between a Person and an Organization
CREATE OR REPLACE VIEW VW_ONT_AFFILIATED_WITH AS
SELECT
    EDGE_ID,
    EDGE_TYPE   AS SUBTYPE,
    SRC_ID,
    DST_ID,
    PROPERTIES,
    START_DATE,
    END_DATE
FROM KG_EDGE
WHERE EDGE_TYPE IN ('EMPLOYED_BY');
