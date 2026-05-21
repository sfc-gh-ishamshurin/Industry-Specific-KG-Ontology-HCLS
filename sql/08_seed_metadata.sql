-- 08_seed_metadata.sql
-- Seed ontology metadata for the HCLS Patient 360 KG.

USE DATABASE HCLS_ONTOLOGY_DB;
USE SCHEMA PATIENT360_KG;

-- ---------------- ONT_CLASS ----------------
INSERT INTO ONT_CLASS (CLASS_ID, CLASS_NAME, PARENT_CLASS_ID, IS_ABSTRACT, NODE_TYPE, DESCRIPTION, ONTOLOGY_IRI) VALUES
    ('cls.thing',           'Thing',          NULL,             TRUE,  NULL,           'Top-level abstract class',                       NULL),
    ('cls.person',          'Person',         'cls.thing',      TRUE,  NULL,           'Abstract: any person',                           'http://schema.org/Person'),
    ('cls.patient',         'Patient',        'cls.person',     FALSE, 'PATIENT',      'Concrete: a patient',                            'http://snomed.info/id/116154003'),
    ('cls.provider',        'Provider',       'cls.person',     FALSE, 'PROVIDER',     'Concrete: a clinician / care provider',          'http://snomed.info/id/158965000'),
    ('cls.org',             'Organization',   'cls.thing',      TRUE,  NULL,           'Abstract: organization',                         'http://schema.org/Organization'),
    ('cls.org_concrete',    'HealthcareOrg',  'cls.org',        FALSE, 'ORGANIZATION', 'Concrete: hospital, clinic, or practice',        NULL),
    ('cls.clinical_event',  'ClinicalEvent',  'cls.thing',      TRUE,  NULL,           'Abstract: any patient-care event',               'http://hl7.org/fhir/Encounter'),
    ('cls.encounter',       'Encounter',      'cls.clinical_event', FALSE, 'ENCOUNTER',  'Concrete: clinical encounter',                 'http://hl7.org/fhir/Encounter'),
    ('cls.diagnosis',       'Diagnosis',      'cls.clinical_event', FALSE, 'DIAGNOSIS',  'Concrete: ICD-10 diagnosis',                   'http://hl7.org/fhir/Condition'),
    ('cls.procedure',       'Procedure',      'cls.clinical_event', FALSE, 'PROCEDURE',  'Concrete: CPT procedure',                      'http://hl7.org/fhir/Procedure'),
    ('cls.lab_result',      'LabResult',      'cls.clinical_event', FALSE, 'LAB_RESULT', 'Concrete: LOINC lab observation',              'http://hl7.org/fhir/Observation'),
    ('cls.therapeutic',     'Therapeutic',    'cls.thing',      TRUE,  NULL,           'Abstract: anything therapeutic',                 NULL),
    ('cls.medication',      'Medication',     'cls.therapeutic', FALSE, 'MEDICATION',  'Concrete: prescribed medication',                 'http://hl7.org/fhir/MedicationRequest');

-- ---------------- ONT_RELATION_DEF ----------------
INSERT INTO ONT_RELATION_DEF (RELATION_ID, RELATION_NAME, EDGE_TYPE, SRC_CLASS_ID, DST_CLASS_ID, INVERSE_RELATION_ID, DESCRIPTION) VALUES
    ('rel.has_encounter',     'has_encounter',     'HAS_ENCOUNTER',   'cls.patient',  'cls.encounter',  'rel.encounter_of',  'Patient has Encounter'),
    ('rel.encounter_of',      'encounter_of',      NULL,              'cls.encounter','cls.patient',    'rel.has_encounter', 'Inverse of has_encounter'),
    ('rel.attended_by',       'attended_by',       'ATTENDED_BY',     'cls.encounter','cls.provider',   'rel.attended',      'Encounter attended by Provider'),
    ('rel.attended',          'attended',          NULL,              'cls.provider', 'cls.encounter',  'rel.attended_by',   'Inverse of attended_by'),
    ('rel.diagnosed_with',    'diagnosed_with',    'DIAGNOSED_WITH',  'cls.encounter','cls.diagnosis',  NULL,                'Encounter resulted in Diagnosis'),
    ('rel.underwent',         'underwent',         'UNDERWENT',       'cls.encounter','cls.procedure',  NULL,                'Encounter included Procedure'),
    ('rel.has_lab',           'has_lab',           'HAS_LAB',         'cls.encounter','cls.lab_result', NULL,                'Encounter produced LabResult'),
    ('rel.prescribed',        'prescribed',        'PRESCRIBED',      'cls.patient',  'cls.medication', NULL,                'Patient prescribed Medication'),
    ('rel.employed_by',       'employed_by',       'EMPLOYED_BY',     'cls.provider', 'cls.org_concrete', NULL,              'Provider employed by Organization'),
    ('rel.primary_care_of',   'primary_care_of',   'PRIMARY_CARE_OF', 'cls.provider', 'cls.patient',    NULL,                'PCP relationship');

-- ---------------- ONT_PROPERTY ----------------
INSERT INTO ONT_PROPERTY (PROPERTY_ID, CLASS_ID, PROPERTY_NAME, DATA_TYPE, IS_REQUIRED, DESCRIPTION) VALUES
    ('p.patient.mrn',           'cls.patient',  'mrn',            'STRING', TRUE,  'Medical record number'),
    ('p.patient.dob',           'cls.patient',  'date_of_birth',  'DATE',   TRUE,  'Date of birth'),
    ('p.patient.sex',           'cls.patient',  'sex',            'STRING', TRUE,  'Birth sex (M/F)'),
    ('p.patient.race',          'cls.patient',  'race',           'STRING', FALSE, 'Race'),
    ('p.patient.ethnicity',     'cls.patient',  'ethnicity',      'STRING', FALSE, 'Ethnicity'),
    ('p.provider.npi',          'cls.provider', 'npi',            'STRING', TRUE,  'National Provider Identifier'),
    ('p.provider.specialty',    'cls.provider', 'specialty',      'STRING', FALSE, 'Provider specialty'),
    ('p.encounter.start',       'cls.encounter','start_date',     'DATE',   TRUE,  'Encounter start date'),
    ('p.encounter.end',         'cls.encounter','end_date',       'DATE',   FALSE, 'Encounter end date'),
    ('p.encounter.type',        'cls.encounter','encounter_type', 'STRING', FALSE, 'Inpatient / Outpatient / ED / Telehealth'),
    ('p.diagnosis.icd10',       'cls.diagnosis','icd10_code',     'STRING', TRUE,  'ICD-10 code'),
    ('p.procedure.cpt',         'cls.procedure','cpt_code',       'STRING', TRUE,  'CPT code'),
    ('p.medication.rxnorm',     'cls.medication','rxnorm_code',   'STRING', FALSE, 'RxNorm code'),
    ('p.lab.loinc',             'cls.lab_result','loinc_code',    'STRING', TRUE,  'LOINC code'),
    ('p.lab.value',             'cls.lab_result','value',         'NUMBER', FALSE, 'Numeric result value');

-- ---------------- ONT_ROLE ----------------
INSERT INTO ONT_ROLE (ROLE_ID, ROLE_NAME, DESCRIPTION) VALUES
    ('role.analyst',  'ANALYST',  'Read-only analytics user'),
    ('role.clinician','CLINICIAN','Read patient + clinical events; write encounter notes'),
    ('role.admin',    'ADMIN',    'Full access');

-- ---------------- ONT_PERMISSION (sample) ----------------
INSERT INTO ONT_PERMISSION (PERMISSION_ID, ROLE_NAME, CLASS_ID, CAN_READ, CAN_WRITE, CAN_DELETE) VALUES
    ('perm.analyst.patient',    'ANALYST',   'cls.patient',         TRUE, FALSE, FALSE),
    ('perm.analyst.event',      'ANALYST',   'cls.clinical_event',  TRUE, FALSE, FALSE),
    ('perm.clinician.patient',  'CLINICIAN', 'cls.patient',         TRUE, TRUE,  FALSE),
    ('perm.clinician.encounter','CLINICIAN', 'cls.encounter',       TRUE, TRUE,  FALSE),
    ('perm.admin.thing',        'ADMIN',     'cls.thing',           TRUE, TRUE,  TRUE);

-- ---------------- ONT_RULE (declarative inference rules) ----------------
INSERT INTO ONT_RULE (RULE_ID, RULE_NAME, RULE_TYPE, DEFINITION, DESCRIPTION)
SELECT
    'rule.inverse.has_encounter',
    'has_encounter inverse',
    'INVERSE',
    PARSE_JSON('{"relation":"rel.has_encounter","inverse":"rel.encounter_of"}'),
    'has_encounter <-> encounter_of'
UNION ALL SELECT
    'rule.inverse.attended_by',
    'attended_by inverse',
    'INVERSE',
    PARSE_JSON('{"relation":"rel.attended_by","inverse":"rel.attended"}'),
    'attended_by <-> attended'
UNION ALL SELECT
    'rule.subclass.patient_is_person',
    'Patient subclass of Person',
    'SUBCLASS',
    PARSE_JSON('{"child":"cls.patient","parent":"cls.person"}'),
    'Patient ⊂ Person'
UNION ALL SELECT
    'rule.subclass.provider_is_person',
    'Provider subclass of Person',
    'SUBCLASS',
    PARSE_JSON('{"child":"cls.provider","parent":"cls.person"}'),
    'Provider ⊂ Person';
