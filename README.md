# Patient 360 on Snowflake — Ontology-Driven KG + Streamlit

A Snowflake-native HCLS demo that mirrors the
[Snowflake-Labs/ontology-on-snowflake](https://github.com/Snowflake-Labs/ontology-on-snowflake)
five-layer pattern for a **Patient 360** use case.

## Layers

| Layer | What it is | Files |
|---|---|---|
| 1. Physical | `KG_NODE` + `KG_EDGE` tables | `sql/01_physical_layer.sql` |
| 2. Ontology metadata | `ONT_CLASS`, `ONT_RELATION_DEF`, ... | `sql/04_ontology_metadata.sql`, `sql/08_seed_metadata.sql` |
| 3. Generated views | Auto-generated abstract views (`VW_ONT_PERSON`, `VW_ONT_CLINICAL_EVENT`, ...) | `sql/05_ontology_views_generator.sql`, `sql/07_abstract_views.sql` |
| 4. Semantic models | 3 Cortex Analyst YAMLs (concrete, ontology, governance) | `semantic_models/` |
| 5. Cortex Agent + traversal | Agent config + recursive-CTE traversal procs | `agent/cortex_agent_config.json`, `sql/10_graph_traversal_procs.sql` |

The Streamlit app (`streamlit_app.py`) ties all five layers together.

## Setup

### 1. Install Python deps

```bash
uv sync
```

### 2. Create DB + load synthetic data (run scripts in order)

```bash
SNOW_CONN=demo_ivan_aws1
for f in sql/0*.sql sql/1*.sql; do
  snow sql -c $SNOW_CONN -f "$f"
done
```

### 3. Generate ontology views and run inference

```bash
snow sql -c $SNOW_CONN -q "USE DATABASE HCLS_ONTOLOGY_DB; USE SCHEMA PATIENT360_KG; CALL SP_GENERATE_ONTOLOGY_VIEWS(); CALL SP_RUN_ONTOLOGY_INFERENCE();"
```

### 4. Upload semantic models to the stage

```bash
snow sql -c $SNOW_CONN -q "PUT file://semantic_models/*.yml @HCLS_ONTOLOGY_DB.PATIENT360_KG.SEMANTIC_MODELS AUTO_COMPRESS=FALSE OVERWRITE=TRUE;"
```

### 5. Run the app

```bash
SNOWFLAKE_CONNECTION=demo_ivan_aws1 uv run streamlit run streamlit_app.py
```

## App tabs

1. **Demographics** — patient card with age, sex, MRN, PCP.
2. **Clinical Timeline** — encounters, diagnoses, procedures, meds, labs ordered by date.
3. **Subgraph** — pyvis 1-2 hop neighborhood from `KG_EDGE`.
4. **Ontology View** — polymorphic queries across `VW_ONT_PERSON`, `VW_ONT_CLINICAL_EVENT`.
5. **Ask Cortex Analyst** — NL Q&A against `patient360_ontology_model.yml` via the Cortex Analyst REST API.

## Synthetic dataset

50 patients, 20 providers, 5 organizations, ~300 encounters with diagnoses (ICD-10), procedures (CPT), medications (RxNorm-style names), and lab results (LOINC names). All generated in pure SQL — no external downloads.

## Out of scope

This demo deliberately does not include unstructured text ingest, vector retrieval, or GraphRAG. The KG + ontology here is the structured spine you would layer GraphRAG on top of.
