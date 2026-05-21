-- 09_load_synthetic_data.sql
-- Generate a self-contained synthetic Patient 360 cohort entirely in SQL.
-- Counts: 5 ORG, 20 PROVIDER, 50 PATIENT, ~300 ENCOUNTER, ~750 DIAGNOSIS,
--        ~450 PROCEDURE, ~120 MEDICATION, ~900 LAB_RESULT.

USE DATABASE HCLS_ONTOLOGY_DB;
USE SCHEMA PATIENT360_KG;

-- Reset (safe: re-runnable demo).
TRUNCATE TABLE KG_EDGE;
TRUNCATE TABLE KG_NODE;

-- =========================================================================
-- ORGANIZATIONS (5)
-- =========================================================================
INSERT INTO KG_NODE (NODE_ID, NODE_TYPE, NAME, PROPERTIES)
SELECT
    'org_' || SEQ8(),
    'ORGANIZATION',
    name,
    OBJECT_CONSTRUCT('org_type', org_type, 'city', city, 'state', state)
FROM (
    SELECT 'Cedar Valley Medical Center' AS name, 'Hospital' AS org_type, 'Boulder' AS city, 'CO' AS state UNION ALL
    SELECT 'Riverbend Health System',          'Hospital',  'Portland', 'OR' UNION ALL
    SELECT 'Lakeside Family Clinic',           'Clinic',    'Madison',  'WI' UNION ALL
    SELECT 'Summit Specialty Group',           'Practice',  'Denver',   'CO' UNION ALL
    SELECT 'Harbor Cardiology Associates',     'Practice',  'Seattle',  'WA'
);

-- =========================================================================
-- PROVIDERS (20)
-- =========================================================================
INSERT INTO KG_NODE (NODE_ID, NODE_TYPE, NAME, PROPERTIES)
SELECT
    'prov_' || s,
    'PROVIDER',
    'Dr. ' ||
        ARRAY_CONSTRUCT('Hayes','Patel','Nguyen','Rivera','Cohen','Adler','Brooks','Singh',
                        'Walker','Diaz','Kim','Reed','Bauer','Lopez','Stone','Chen',
                        'Foster','Mehta','Quinn','Yates')[s::INT - 1] || ', MD',
    OBJECT_CONSTRUCT(
        'npi', LPAD((1000000000 + s * 31)::STRING, 10, '0'),
        'specialty',
            ARRAY_CONSTRUCT('Family Medicine','Internal Medicine','Cardiology','Endocrinology',
                            'Pulmonology','Oncology','Pediatrics','Neurology',
                            'Family Medicine','Internal Medicine','Cardiology','Endocrinology',
                            'Pulmonology','Oncology','Pediatrics','Neurology',
                            'Family Medicine','Internal Medicine','Cardiology','Pulmonology')[s::INT - 1],
        'role', CASE WHEN s <= 8 THEN 'PCP' ELSE 'Specialist' END
    )
FROM (
    SELECT SEQ8() + 1 AS s
    FROM TABLE(GENERATOR(ROWCOUNT => 20))
);

-- =========================================================================
-- PATIENTS (50)
-- =========================================================================
INSERT INTO KG_NODE (NODE_ID, NODE_TYPE, NAME, PROPERTIES)
SELECT
    'pat_' || s,
    'PATIENT',
    ARRAY_CONSTRUCT('Alex','Jordan','Taylor','Casey','Morgan','Riley','Avery','Quinn',
                    'Drew','Reese','Jamie','Cameron','Skyler','Rowan','Sage','Devon',
                    'Hayden','Emerson','Kai','Logan')[MOD(s, 20)::INT] || ' ' ||
    ARRAY_CONSTRUCT('Bennett','Carter','Dawson','Ellis','Fischer','Garcia','Hughes','Ibarra',
                    'Johnson','Khan','Lopez','Martinez','Nguyen','Owens','Park','Quintero',
                    'Rivera','Smith','Tanaka','Underwood')[MOD(s * 7, 20)::INT],
    OBJECT_CONSTRUCT(
        'mrn', 'MRN' || LPAD(s::STRING, 6, '0'),
        'date_of_birth', DATEADD(DAY, -UNIFORM(6500, 30000, RANDOM()), CURRENT_DATE())::STRING,
        'sex', CASE WHEN MOD(s, 2) = 0 THEN 'F' ELSE 'M' END,
        'race', ARRAY_CONSTRUCT('White','Black or African American','Asian','American Indian','Other')[MOD(s, 5)::INT],
        'ethnicity', CASE WHEN MOD(s, 4) = 0 THEN 'Hispanic or Latino' ELSE 'Not Hispanic or Latino' END,
        'marital_status', ARRAY_CONSTRUCT('Single','Married','Divorced','Widowed')[MOD(s, 4)::INT],
        'zipcode', LPAD((80000 + MOD(s * 13, 9999))::STRING, 5, '0')
    )
FROM (
    SELECT SEQ8() + 1 AS s
    FROM TABLE(GENERATOR(ROWCOUNT => 50))
);

-- =========================================================================
-- ENCOUNTERS (~6 per patient → 300)
-- =========================================================================
INSERT INTO KG_NODE (NODE_ID, NODE_TYPE, NAME, PROPERTIES)
WITH params AS (
    SELECT
        SEQ8() + 1                  AS enc_seq,
        MOD(SEQ8(), 50) + 1         AS patient_seq,
        DATEADD(DAY, -UNIFORM(0, 730, RANDOM()), CURRENT_DATE()) AS start_dt
    FROM TABLE(GENERATOR(ROWCOUNT => 300))
)
SELECT
    'enc_' || enc_seq,
    'ENCOUNTER',
    'Encounter ' || enc_seq,
    OBJECT_CONSTRUCT(
        'encounter_type', ARRAY_CONSTRUCT('Outpatient','Inpatient','Emergency','Telehealth')[MOD(enc_seq, 4)::INT],
        'start_date', start_dt::STRING,
        'end_date',   DATEADD(DAY, MOD(enc_seq, 5), start_dt)::STRING,
        'reason', ARRAY_CONSTRUCT('Annual physical','Chest pain','Follow-up','Lab review',
                                  'Medication refill','New symptom','Specialist referral',
                                  'Pre-op evaluation')[MOD(enc_seq, 8)::INT]
    )
FROM params;

-- =========================================================================
-- DIAGNOSES (~2.5 per encounter → 750)
-- =========================================================================
INSERT INTO KG_NODE (NODE_ID, NODE_TYPE, NAME, PROPERTIES)
WITH icd AS (
    SELECT
        t.icd10_code,
        t.description,
        (ROW_NUMBER() OVER (ORDER BY t.icd10_code) - 1) AS idx
    FROM (VALUES
        ('E11.9',  'Type 2 diabetes mellitus without complications'),
        ('I10',    'Essential (primary) hypertension'),
        ('J45.909','Unspecified asthma, uncomplicated'),
        ('I25.10', 'Atherosclerotic heart disease of native coronary artery'),
        ('M54.50', 'Low back pain, unspecified'),
        ('F41.9',  'Anxiety disorder, unspecified'),
        ('F32.9',  'Major depressive disorder, single episode, unspecified'),
        ('K21.9',  'Gastroesophageal reflux disease without esophagitis'),
        ('N39.0',  'Urinary tract infection, site not specified'),
        ('J06.9',  'Acute upper respiratory infection, unspecified')
    ) AS t(icd10_code, description)
),
params AS (
    SELECT
        SEQ8() + 1                  AS dx_seq,
        MOD(SEQ8(), 300) + 1        AS enc_seq,
        MOD(SEQ8(), 10)             AS dx_idx
    FROM TABLE(GENERATOR(ROWCOUNT => 750))
)
SELECT
    'dx_' || p.dx_seq,
    'DIAGNOSIS',
    icd.description,
    OBJECT_CONSTRUCT(
        'icd10_code', icd.icd10_code,
        'description', icd.description,
        'diagnosis_date', DATEADD(DAY, -UNIFORM(0, 730, RANDOM()), CURRENT_DATE())::STRING,
        'status', CASE WHEN MOD(p.dx_seq, 7) = 0 THEN 'resolved' ELSE 'active' END
    )
FROM params p
JOIN icd ON icd.idx = p.dx_idx;

-- =========================================================================
-- PROCEDURES (~1.5 per encounter → 450)
-- =========================================================================
INSERT INTO KG_NODE (NODE_ID, NODE_TYPE, NAME, PROPERTIES)
WITH cpt AS (
    SELECT
        t.cpt_code,
        t.description,
        (ROW_NUMBER() OVER (ORDER BY t.cpt_code) - 1) AS idx
    FROM (VALUES
        ('99213', 'Office visit, established patient, low complexity'),
        ('99214', 'Office visit, established patient, moderate complexity'),
        ('93000', '12-lead ECG with interpretation'),
        ('80053', 'Comprehensive metabolic panel'),
        ('85025', 'Complete blood count with differential'),
        ('71046', 'Chest X-ray, two views'),
        ('45378', 'Diagnostic colonoscopy'),
        ('20610', 'Joint aspiration / injection, major joint')
    ) AS t(cpt_code, description)
),
params AS (
    SELECT
        SEQ8() + 1            AS proc_seq,
        MOD(SEQ8(), 300) + 1  AS enc_seq,
        MOD(SEQ8(), 8)        AS proc_idx
    FROM TABLE(GENERATOR(ROWCOUNT => 450))
)
SELECT
    'proc_' || p.proc_seq,
    'PROCEDURE',
    cpt.description,
    OBJECT_CONSTRUCT(
        'cpt_code', cpt.cpt_code,
        'description', cpt.description,
        'procedure_date', DATEADD(DAY, -UNIFORM(0, 730, RANDOM()), CURRENT_DATE())::STRING
    )
FROM params p
JOIN cpt ON cpt.idx = p.proc_idx;

-- =========================================================================
-- MEDICATIONS (~2.4 per patient → 120)
-- =========================================================================
INSERT INTO KG_NODE (NODE_ID, NODE_TYPE, NAME, PROPERTIES)
WITH rx AS (
    SELECT
        t.rxnorm_code,
        t.description,
        (ROW_NUMBER() OVER (ORDER BY t.rxnorm_code) - 1) AS idx
    FROM (VALUES
        ('860975', 'Metformin 500 MG Oral Tablet'),
        ('314076', 'Lisinopril 10 MG Oral Tablet'),
        ('617314', 'Atorvastatin 20 MG Oral Tablet'),
        ('745679', 'Albuterol 90 MCG Inhaler'),
        ('309309', 'Sertraline 50 MG Oral Tablet'),
        ('198440', 'Omeprazole 20 MG Oral Capsule'),
        ('314231', 'Amlodipine 5 MG Oral Tablet'),
        ('197361', 'Levothyroxine 50 MCG Oral Tablet')
    ) AS t(rxnorm_code, description)
),
params AS (
    SELECT
        SEQ8() + 1            AS med_seq,
        MOD(SEQ8(), 50) + 1   AS patient_seq,
        MOD(SEQ8(), 8)        AS rx_idx
    FROM TABLE(GENERATOR(ROWCOUNT => 120))
)
SELECT
    'med_' || p.med_seq,
    'MEDICATION',
    rx.description,
    OBJECT_CONSTRUCT(
        'rxnorm_code', rx.rxnorm_code,
        'dose', SPLIT_PART(rx.description, ' ', 2) || ' ' || SPLIT_PART(rx.description, ' ', 3),
        'route', 'oral',
        'start_date', DATEADD(DAY, -UNIFORM(0, 730, RANDOM()), CURRENT_DATE())::STRING,
        'end_date', NULL
    )
FROM params p
JOIN rx ON rx.idx = p.rx_idx;

-- =========================================================================
-- LAB RESULTS (~3 per encounter → 900)
-- =========================================================================
INSERT INTO KG_NODE (NODE_ID, NODE_TYPE, NAME, PROPERTIES)
WITH loinc AS (
    SELECT
        t.loinc_code,
        t.description,
        t.ref_low,
        t.ref_high,
        t.unit,
        (ROW_NUMBER() OVER (ORDER BY t.loinc_code) - 1) AS idx
    FROM (VALUES
        ('4548-4',  'Hemoglobin A1c',                   4.0,  6.0,   '%'),
        ('2345-7',  'Glucose, serum',                   70.0, 110.0, 'mg/dL'),
        ('2160-0',  'Creatinine, serum',                0.6,  1.3,   'mg/dL'),
        ('2093-3',  'Cholesterol, total',               125.0,200.0, 'mg/dL'),
        ('2085-9',  'HDL cholesterol',                  40.0, 100.0, 'mg/dL'),
        ('13457-7', 'LDL cholesterol (calculated)',     0.0,  100.0, 'mg/dL'),
        ('789-8',   'Erythrocytes [#/volume] in Blood', 4.2,  5.9,   '10^12/L'),
        ('718-7',   'Hemoglobin [Mass/volume] in Blood',12.0, 17.0,  'g/dL')
    ) AS t(loinc_code, description, ref_low, ref_high, unit)
),
params AS (
    SELECT
        SEQ8() + 1            AS lab_seq,
        MOD(SEQ8(), 300) + 1  AS enc_seq,
        MOD(SEQ8(), 8)        AS loinc_idx,
        UNIFORM(50, 250, RANDOM()) / 10.0 AS raw_val
    FROM TABLE(GENERATOR(ROWCOUNT => 900))
)
SELECT
    'lab_' || p.lab_seq,
    'LAB_RESULT',
    loinc.description,
    OBJECT_CONSTRUCT(
        'loinc_code', loinc.loinc_code,
        'value', p.raw_val,
        'unit', loinc.unit,
        'reference_low', loinc.ref_low,
        'reference_high', loinc.ref_high,
        'abnormal_flag',
            CASE
                WHEN p.raw_val < loinc.ref_low  THEN 'L'
                WHEN p.raw_val > loinc.ref_high THEN 'H'
                ELSE 'N'
            END,
        'result_date', DATEADD(DAY, -UNIFORM(0, 730, RANDOM()), CURRENT_DATE())::STRING
    )
FROM params p
JOIN loinc ON loinc.idx = p.loinc_idx;

-- =========================================================================
-- EDGES
-- =========================================================================

-- HAS_ENCOUNTER: Patient -> Encounter (one per encounter, deterministic by enc_seq)
INSERT INTO KG_EDGE (EDGE_ID, EDGE_TYPE, SRC_ID, DST_ID, START_DATE, END_DATE)
SELECT
    'e_has_enc_' || enc_n,
    'HAS_ENCOUNTER',
    'pat_' || patient_n,
    'enc_' || enc_n,
    DATEADD(DAY, -UNIFORM(0, 730, RANDOM()), CURRENT_DATE()),
    NULL
FROM (
    SELECT SEQ8() + 1 AS enc_n, MOD(SEQ8(), 50) + 1 AS patient_n
    FROM TABLE(GENERATOR(ROWCOUNT => 300))
);

-- ATTENDED_BY: Encounter -> Provider
INSERT INTO KG_EDGE (EDGE_ID, EDGE_TYPE, SRC_ID, DST_ID, PROPERTIES, START_DATE)
SELECT
    'e_att_' || enc_n,
    'ATTENDED_BY',
    'enc_' || enc_n,
    'prov_' || (MOD(enc_n * 3, 20) + 1),
    OBJECT_CONSTRUCT('role', CASE WHEN MOD(enc_n, 5) = 0 THEN 'attending' ELSE 'consult' END),
    DATEADD(DAY, -UNIFORM(0, 730, RANDOM()), CURRENT_DATE())
FROM (
    SELECT SEQ8() + 1 AS enc_n
    FROM TABLE(GENERATOR(ROWCOUNT => 300))
);

-- DIAGNOSED_WITH: Encounter -> Diagnosis
INSERT INTO KG_EDGE (EDGE_ID, EDGE_TYPE, SRC_ID, DST_ID, PROPERTIES, START_DATE)
SELECT
    'e_dx_' || dx_n,
    'DIAGNOSED_WITH',
    'enc_' || (MOD(dx_n - 1, 300) + 1),
    'dx_' || dx_n,
    OBJECT_CONSTRUCT('primary', MOD(dx_n, 4) = 0),
    DATEADD(DAY, -UNIFORM(0, 730, RANDOM()), CURRENT_DATE())
FROM (
    SELECT SEQ8() + 1 AS dx_n
    FROM TABLE(GENERATOR(ROWCOUNT => 750))
);

-- UNDERWENT: Encounter -> Procedure
INSERT INTO KG_EDGE (EDGE_ID, EDGE_TYPE, SRC_ID, DST_ID, START_DATE)
SELECT
    'e_proc_' || proc_n,
    'UNDERWENT',
    'enc_' || (MOD(proc_n - 1, 300) + 1),
    'proc_' || proc_n,
    DATEADD(DAY, -UNIFORM(0, 730, RANDOM()), CURRENT_DATE())
FROM (
    SELECT SEQ8() + 1 AS proc_n
    FROM TABLE(GENERATOR(ROWCOUNT => 450))
);

-- PRESCRIBED: Patient -> Medication
INSERT INTO KG_EDGE (EDGE_ID, EDGE_TYPE, SRC_ID, DST_ID, PROPERTIES, START_DATE, END_DATE)
SELECT
    'e_rx_' || med_n,
    'PRESCRIBED',
    'pat_' || (MOD(med_n - 1, 50) + 1),
    'med_' || med_n,
    OBJECT_CONSTRUCT('prescribing_provider', 'prov_' || (MOD(med_n, 20) + 1)),
    DATEADD(DAY, -UNIFORM(0, 730, RANDOM()), CURRENT_DATE()),
    NULL
FROM (
    SELECT SEQ8() + 1 AS med_n
    FROM TABLE(GENERATOR(ROWCOUNT => 120))
);

-- HAS_LAB: Encounter -> LabResult
INSERT INTO KG_EDGE (EDGE_ID, EDGE_TYPE, SRC_ID, DST_ID, START_DATE)
SELECT
    'e_lab_' || lab_n,
    'HAS_LAB',
    'enc_' || (MOD(lab_n - 1, 300) + 1),
    'lab_' || lab_n,
    DATEADD(DAY, -UNIFORM(0, 730, RANDOM()), CURRENT_DATE())
FROM (
    SELECT SEQ8() + 1 AS lab_n
    FROM TABLE(GENERATOR(ROWCOUNT => 900))
);

-- EMPLOYED_BY: Provider -> Organization
INSERT INTO KG_EDGE (EDGE_ID, EDGE_TYPE, SRC_ID, DST_ID, START_DATE)
SELECT
    'e_emp_' || prov_n,
    'EMPLOYED_BY',
    'prov_' || prov_n,
    'org_' || MOD(prov_n - 1, 5),
    DATEADD(YEAR, -UNIFORM(1, 15, RANDOM()), CURRENT_DATE())
FROM (
    SELECT SEQ8() + 1 AS prov_n
    FROM TABLE(GENERATOR(ROWCOUNT => 20))
);

-- PRIMARY_CARE_OF: PCP Provider (1..8) -> Patient (one PCP per patient)
INSERT INTO KG_EDGE (EDGE_ID, EDGE_TYPE, SRC_ID, DST_ID, START_DATE)
SELECT
    'e_pcp_' || patient_n,
    'PRIMARY_CARE_OF',
    'prov_' || (MOD(patient_n - 1, 8) + 1),
    'pat_' || patient_n,
    DATEADD(YEAR, -UNIFORM(1, 5, RANDOM()), CURRENT_DATE())
FROM (
    SELECT SEQ8() + 1 AS patient_n
    FROM TABLE(GENERATOR(ROWCOUNT => 50))
);
