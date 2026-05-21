-- 00_setup.sql
-- Database, schema, warehouse, stages for the Patient 360 KG + ontology demo.

USE ROLE ACCOUNTADMIN;

CREATE DATABASE IF NOT EXISTS HCLS_ONTOLOGY_DB
    COMMENT = 'HCLS Patient 360 ontology + knowledge graph demo';

USE DATABASE HCLS_ONTOLOGY_DB;

CREATE SCHEMA IF NOT EXISTS PATIENT360_KG
    COMMENT = 'Patient 360 KG: nodes, edges, ontology metadata, semantic models';

USE SCHEMA PATIENT360_KG;

-- Stage for the 3 Cortex Analyst semantic model YAMLs.
CREATE STAGE IF NOT EXISTS SEMANTIC_MODELS
    DIRECTORY = (ENABLE = TRUE)
    COMMENT = 'Cortex Analyst semantic model YAMLs for Patient 360';

-- Stage for the Cortex Agent JSON config.
CREATE STAGE IF NOT EXISTS AGENT_CONFIG
    DIRECTORY = (ENABLE = TRUE)
    COMMENT = 'Cortex Agent configuration for Patient 360';
