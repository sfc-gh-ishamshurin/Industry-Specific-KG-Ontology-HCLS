"""Patient 360 on Snowflake — Streamlit app.

Five tabs that span all five layers of the ontology stack:
  1. Demographics            (Layer 1: V_PATIENT)
  2. Clinical Timeline       (Layer 1: V_ENCOUNTER + V_DIAGNOSIS + ...)
  3. Subgraph                (Layer 1: KG_EDGE recursive walk)
  4. Polymorphic / Ontology  (Layer 3: VW_ONT_PERSON, VW_ONT_CLINICAL_EVENT)
  5. Ask Cortex Analyst      (Layer 4 + 5: REST call to /api/v2/cortex/analyst/message)
"""

from __future__ import annotations

import json
import os
from datetime import date

import altair as alt
import pandas as pd
import streamlit as st

# ---------------------------------------------------------------------------
# Page + connection
# ---------------------------------------------------------------------------

st.set_page_config(
    page_title="Patient 360 — Ontology on Snowflake",
    page_icon=":hospital:",
    layout="wide",
)

CONNECTION_NAME = os.environ.get("SNOWFLAKE_CONNECTION", "demo_ivan_aws1")
DATABASE = "HCLS_ONTOLOGY_DB"
SCHEMA = "PATIENT360_KG"
ONTOLOGY_MODEL_STAGE_PATH = (
    f"@{DATABASE}.{SCHEMA}.SEMANTIC_MODELS/patient360_ontology_model.yml"
)


class _SfConn:
    """Tiny shim mirroring the bits of st.connection('snowflake') we use:
    .query(sql, params=...) and .session() for Cortex Analyst REST.
    Bypasses st.connection because Streamlit's factory keyword `connection_name`
    collides with the same kwarg on snowflake.connector.connect.
    """

    def __init__(self, connection_name: str):
        import snowflake.connector

        snowflake.connector.paramstyle = "qmark"
        self._connection_name = connection_name
        self._conn = snowflake.connector.connect(connection_name=connection_name)
        self._session = None

    def _reconnect(self) -> None:
        import snowflake.connector

        try:
            if self._conn is not None:
                self._conn.close()
        except Exception:
            pass
        self._session = None
        self._conn = snowflake.connector.connect(
            connection_name=self._connection_name
        )

    @staticmethod
    def _is_auth_expired(exc: Exception) -> bool:
        msg = str(exc)
        # Snowflake auth/token expiry surfaces as 390114 / 390195 / 08001
        return any(
            code in msg
            for code in ("390114", "390195", "390302", "Authentication token has expired")
        )

    def query(self, sql: str, params=None, ttl: int | None = None):
        for attempt in range(2):
            cur = self._conn.cursor()
            try:
                cur.execute(sql, params=params)
                try:
                    return cur.fetch_pandas_all()
                except Exception:
                    # Procedure-returning-table calls don't expose Arrow results,
                    # so fall back to plain row fetch and rebuild the DataFrame.
                    rows = cur.fetchall()
                    cols = [c[0] for c in cur.description] if cur.description else []
                    return pd.DataFrame(rows, columns=cols)
            except Exception as exc:
                if attempt == 0 and self._is_auth_expired(exc):
                    self._reconnect()
                    continue
                raise
            finally:
                cur.close()

    def session(self):
        if self._session is None:
            from snowflake.snowpark import Session

            self._session = Session.builder.configs(
                {"connection": self._conn}
            ).create()
        return self._session


@st.cache_resource
def get_connection() -> "_SfConn":
    return _SfConn(CONNECTION_NAME)


conn = get_connection()


def q(sql: str, params: tuple | list | None = None, ttl: int = 300) -> pd.DataFrame:
    """Cached parameterized query helper."""
    return _q(sql, tuple(params) if params else (), ttl)


@st.cache_data(ttl=300, show_spinner=False)
def _q(sql: str, params: tuple, ttl: int) -> pd.DataFrame:
    return conn.query(sql, params=list(params) if params else None, ttl=ttl)


# ---------------------------------------------------------------------------
# Sidebar — patient picker
# ---------------------------------------------------------------------------

st.sidebar.title("Patient 360")
st.sidebar.caption(f"Connection: `{CONNECTION_NAME}`")

if st.sidebar.button("Reconnect to Snowflake", use_container_width=True):
    try:
        conn._reconnect()
    except Exception:
        get_connection.clear()
    _q.clear()
    st.rerun()

try:
    patients_df = q(
        f"""
        SELECT NODE_ID, NAME, MRN, AGE, SEX
        FROM {DATABASE}.{SCHEMA}.V_PATIENT
        ORDER BY NAME
        """
    )
except Exception as exc:  # noqa: BLE001
    if _SfConn._is_auth_expired(exc):
        # Hard-reset the cached resource so the next run rebuilds the connection.
        get_connection.clear()
        _q.clear()
        st.error(
            "Snowflake auth token expired. Click **Reconnect to Snowflake** in the "
            "sidebar (or rerun) to refresh your session."
        )
        st.stop()
    raise

if patients_df.empty:
    st.sidebar.error(
        "No patients found. Run the SQL setup scripts in `sql/` first."
    )
    st.stop()

patients_df["LABEL"] = (
    patients_df["NAME"]
    + "  ·  MRN "
    + patients_df["MRN"].astype(str)
    + "  ·  "
    + patients_df["AGE"].astype(str)
    + " "
    + patients_df["SEX"].astype(str)
)

selected_label = st.sidebar.selectbox(
    "Primary patient (drives Demographics / Timeline / Ontology / Analyst tabs)",
    options=patients_df["LABEL"].tolist(),
)
selected_row = patients_df[patients_df["LABEL"] == selected_label].iloc[0]
patient_id: str = selected_row["NODE_ID"]
patient_name: str = selected_row["NAME"]

st.sidebar.markdown("**Subgraph cohort**")
all_patients = st.sidebar.checkbox("All patients", value=False)
if all_patients:
    cohort_labels = patients_df["LABEL"].tolist()
    st.sidebar.caption(
        f"Subgraph will overlay all {len(cohort_labels)} patients."
    )
else:
    cohort_labels = st.sidebar.multiselect(
        "Add more patients to the subgraph (primary is always included)",
        options=[
            label for label in patients_df["LABEL"].tolist() if label != selected_label
        ],
        default=[],
    )
    cohort_labels = [selected_label] + cohort_labels

cohort_ids: list[str] = (
    patients_df.loc[patients_df["LABEL"].isin(cohort_labels), "NODE_ID"].tolist()
)
focal_ids: set[str] = set(cohort_ids)

st.sidebar.markdown("---")
st.sidebar.markdown(
    "**Layers**\n\n"
    "1. KG_NODE / KG_EDGE\n"
    "2. ONT_CLASS / ONT_RELATION_DEF\n"
    "3. VW_ONT_* views\n"
    "4. Cortex Analyst semantic models\n"
    "5. Cortex Agent + traversal SPs"
)

# ---------------------------------------------------------------------------
# Tabs
# ---------------------------------------------------------------------------

tab_demo, tab_timeline, tab_graph, tab_onto, tab_chat = st.tabs(
    [
        "Demographics",
        "Clinical Timeline",
        "Subgraph",
        "Ontology View",
        "Ask Cortex Analyst",
    ]
)

# --------------------------- Demographics ----------------------------------

with tab_demo:
    st.subheader(f"{patient_name}")
    pat = q(
        f"""
        SELECT *
        FROM {DATABASE}.{SCHEMA}.V_PATIENT
        WHERE NODE_ID = ?
        """,
        params=[patient_id],
    ).iloc[0]

    pcp = q(
        f"""
        SELECT pr.NAME AS PCP_NAME, pr.SPECIALTY AS PCP_SPECIALTY
        FROM {DATABASE}.{SCHEMA}.V_PRIMARY_CARE_OF pc
        JOIN {DATABASE}.{SCHEMA}.V_PROVIDER pr ON pc.PROVIDER_ID = pr.NODE_ID
        WHERE pc.PATIENT_ID = ?
        LIMIT 1
        """,
        params=[patient_id],
    )

    c1, c2, c3, c4 = st.columns(4)
    c1.metric("Age", int(pat["AGE"]) if pd.notnull(pat["AGE"]) else "—")
    c2.metric("Sex", pat["SEX"] or "—")
    c3.metric("MRN", pat["MRN"] or "—")
    c4.metric(
        "Primary Care",
        pcp.iloc[0]["PCP_NAME"] if not pcp.empty else "—",
        delta=pcp.iloc[0]["PCP_SPECIALTY"] if not pcp.empty else None,
        delta_color="off",
    )

    st.markdown("##### Profile")
    profile = pd.DataFrame(
        {
            "Attribute": [
                "Date of Birth",
                "Race",
                "Ethnicity",
                "Marital status",
                "Zip code",
            ],
            "Value": [
                pat["DATE_OF_BIRTH"],
                pat["RACE"],
                pat["ETHNICITY"],
                pat["MARITAL_STATUS"],
                pat["ZIPCODE"],
            ],
        }
    )
    st.dataframe(profile, hide_index=True, use_container_width=True)

    counts = q(
        f"""
        WITH enc AS (
            SELECT ENCOUNTER_ID
            FROM {DATABASE}.{SCHEMA}.V_HAS_ENCOUNTER
            WHERE PATIENT_ID = ?
        )
        SELECT
            (SELECT COUNT(*) FROM enc)                                           AS n_encounters,
            (SELECT COUNT(*) FROM {DATABASE}.{SCHEMA}.V_DIAGNOSED_WITH WHERE ENCOUNTER_ID IN (SELECT ENCOUNTER_ID FROM enc)) AS n_diagnoses,
            (SELECT COUNT(*) FROM {DATABASE}.{SCHEMA}.V_UNDERWENT      WHERE ENCOUNTER_ID IN (SELECT ENCOUNTER_ID FROM enc)) AS n_procedures,
            (SELECT COUNT(*) FROM {DATABASE}.{SCHEMA}.V_HAS_LAB        WHERE ENCOUNTER_ID IN (SELECT ENCOUNTER_ID FROM enc)) AS n_labs,
            (SELECT COUNT(*) FROM {DATABASE}.{SCHEMA}.V_PRESCRIBED     WHERE PATIENT_ID = ?)                                AS n_meds
        """,
        params=[patient_id, patient_id],
    ).iloc[0]

    st.markdown("##### Care summary")
    cs = st.columns(5)
    cs[0].metric("Encounters", int(counts["N_ENCOUNTERS"] or 0))
    cs[1].metric("Diagnoses", int(counts["N_DIAGNOSES"] or 0))
    cs[2].metric("Procedures", int(counts["N_PROCEDURES"] or 0))
    cs[3].metric("Labs", int(counts["N_LABS"] or 0))
    cs[4].metric("Medications", int(counts["N_MEDS"] or 0))

# --------------------------- Clinical Timeline -----------------------------

with tab_timeline:
    st.subheader("Clinical timeline")

    timeline = q(
        f"""
        WITH patient_encounters AS (
            SELECT ENCOUNTER_ID
            FROM {DATABASE}.{SCHEMA}.V_HAS_ENCOUNTER
            WHERE PATIENT_ID = ?
        )
        SELECT 'Encounter'   AS EVENT_TYPE, e.NAME AS NAME, e.START_DATE AS EVENT_DATE,
               e.ENCOUNTER_TYPE AS DETAIL
        FROM {DATABASE}.{SCHEMA}.V_ENCOUNTER e
        JOIN patient_encounters pe ON e.NODE_ID = pe.ENCOUNTER_ID
        UNION ALL
        SELECT 'Diagnosis',     d.DESCRIPTION,         d.DIAGNOSIS_DATE, d.ICD10_CODE
        FROM {DATABASE}.{SCHEMA}.V_DIAGNOSED_WITH dw
        JOIN {DATABASE}.{SCHEMA}.V_DIAGNOSIS d ON dw.DIAGNOSIS_ID = d.NODE_ID
        WHERE dw.ENCOUNTER_ID IN (SELECT ENCOUNTER_ID FROM patient_encounters)
        UNION ALL
        SELECT 'Procedure',     pr.DESCRIPTION,        pr.PROCEDURE_DATE, pr.CPT_CODE
        FROM {DATABASE}.{SCHEMA}.V_UNDERWENT u
        JOIN {DATABASE}.{SCHEMA}.V_PROCEDURE pr ON u.PROCEDURE_ID = pr.NODE_ID
        WHERE u.ENCOUNTER_ID IN (SELECT ENCOUNTER_ID FROM patient_encounters)
        UNION ALL
        SELECT 'Lab Result',    l.NAME,                l.RESULT_DATE,
               l.ABNORMAL_FLAG || ' ' || COALESCE(l.VALUE::STRING, '') || ' ' || COALESCE(l.UNIT, '')
        FROM {DATABASE}.{SCHEMA}.V_HAS_LAB hl
        JOIN {DATABASE}.{SCHEMA}.V_LAB_RESULT l ON hl.LAB_RESULT_ID = l.NODE_ID
        WHERE hl.ENCOUNTER_ID IN (SELECT ENCOUNTER_ID FROM patient_encounters)
        UNION ALL
        SELECT 'Medication',    m.NAME,                m.START_DATE,      m.DOSE
        FROM {DATABASE}.{SCHEMA}.V_PRESCRIBED p
        JOIN {DATABASE}.{SCHEMA}.V_MEDICATION m ON p.MEDICATION_ID = m.NODE_ID
        WHERE p.PATIENT_ID = ?
        ORDER BY EVENT_DATE DESC
        """,
        params=[patient_id, patient_id],
    )

    if timeline.empty:
        st.info("This patient has no clinical events.")
    else:
        timeline["EVENT_DATE"] = pd.to_datetime(timeline["EVENT_DATE"])
        chart = (
            alt.Chart(timeline)
            .mark_circle(size=140, opacity=0.7)
            .encode(
                x=alt.X("EVENT_DATE:T", title="Date"),
                y=alt.Y("EVENT_TYPE:N", title=None, sort="-x"),
                color=alt.Color("EVENT_TYPE:N", legend=alt.Legend(orient="bottom")),
                tooltip=["EVENT_DATE:T", "EVENT_TYPE:N", "NAME:N", "DETAIL:N"],
            )
            .properties(height=300)
        )
        st.altair_chart(chart, use_container_width=True)
        st.dataframe(timeline, hide_index=True, use_container_width=True)

# --------------------------- Subgraph (Plotly 3D) --------------------------

with tab_graph:
    if len(cohort_ids) > 1:
        st.subheader(f"Knowledge graph — {len(cohort_ids)} patients")
    else:
        st.subheader("Patient knowledge graph")
    st.caption(
        "Interactive 3D view of the cohort's KG neighborhood. "
        "Drag to rotate, scroll to zoom, hover nodes/edges for details."
    )

    ctrl1, ctrl2, ctrl3, ctrl4, ctrl5 = st.columns([1, 1, 1.1, 1, 1])
    with ctrl1:
        hops = st.slider("Hops", 1, 4, 2)
    with ctrl2:
        view_mode = st.radio(
            "View", ["3D", "2D"], horizontal=True, index=0, key="graph_view_mode"
        )
    with ctrl3:
        layout_choice = st.selectbox(
            "Layout", ["Spring", "Kamada-Kawai", "Spherical"], index=2
        )
    with ctrl4:
        show_labels = st.checkbox("Show labels", value=False)
    with ctrl5:
        auto_spin = st.checkbox("Auto-spin", value=False)

    # Bind variables aren't permitted inside TABLE(udtf(...)). Patient ids come
    # from a dropdown of canonical IDs and hops from a slider [1,4], so inlining
    # is safe here.
    edge_frames: list[pd.DataFrame] = []
    for pid in cohort_ids:
        safe_pid = str(pid).replace("'", "''")
        df_part = q(
            f"""
            SELECT *
            FROM TABLE({DATABASE}.{SCHEMA}.SP_GET_PATIENT_SUBGRAPH('{safe_pid}', {int(hops)}))
            """
        )
        if not df_part.empty:
            edge_frames.append(df_part)

    if edge_frames:
        edges = (
            pd.concat(edge_frames, ignore_index=True)
            .drop_duplicates(subset=["EDGE_ID"])
            .reset_index(drop=True)
        )
    else:
        edges = pd.DataFrame(
            columns=["HOP", "EDGE_ID", "EDGE_TYPE", "SRC_ID", "DST_ID", "START_DATE"]
        )

    if len(cohort_ids) > 1:
        st.caption(
            f"Overlaying subgraphs for **{len(cohort_ids)} patients** "
            f"({len(edges):,} unique edges)."
        )

    if edges.empty:
        st.info("No edges in this patient's neighborhood.")
    else:
        # Safety cap — at 3-4 hops on a hub patient the recursive walk can
        # return tens of thousands of edges; truncate so the browser stays alive.
        EDGE_CAP = 1500
        original_edge_count = len(edges)
        if original_edge_count > EDGE_CAP:
            # Keep nearest hops first so the focal patient stays well-connected.
            edges = edges.sort_values("HOP").head(EDGE_CAP).reset_index(drop=True)
            st.info(
                f"Showing {EDGE_CAP:,} of {original_edge_count:,} edges — "
                "try reducing Hops or filtering node types for a less crowded view."
            )

        node_ids = pd.unique(
            pd.concat([edges["SRC_ID"], edges["DST_ID"]]).dropna()
        ).tolist()

        if node_ids:
            placeholders = ",".join(["?"] * len(node_ids))
            nodes_df = q(
                f"""
                SELECT NODE_ID, NODE_TYPE, NAME
                FROM {DATABASE}.{SCHEMA}.KG_NODE
                WHERE NODE_ID IN ({placeholders})
                """,
                params=node_ids,
            )
        else:
            nodes_df = pd.DataFrame(columns=["NODE_ID", "NODE_TYPE", "NAME"])

        # Filter by node type
        type_options = sorted(nodes_df["NODE_TYPE"].dropna().unique().tolist())
        selected_types = st.multiselect(
            "Filter node types (empty = show all)",
            options=type_options,
            default=[],
        )
        if selected_types:
            keep_ids = set(
                nodes_df.loc[nodes_df["NODE_TYPE"].isin(selected_types), "NODE_ID"]
            )
            # Always keep the focal patients
            keep_ids.update(focal_ids)
            nodes_df = nodes_df[nodes_df["NODE_ID"].isin(keep_ids)]
            edges = edges[
                edges["SRC_ID"].isin(keep_ids) & edges["DST_ID"].isin(keep_ids)
            ]

        try:
            import networkx as nx
            import plotly.graph_objects as go

            color_map = {
                "PATIENT": "#29B5E8",
                "PROVIDER": "#11567F",
                "ENCOUNTER": "#75BBE1",
                "DIAGNOSIS": "#FFA600",
                "PROCEDURE": "#A77AFA",
                "MEDICATION": "#26C281",
                "LAB_RESULT": "#F25C54",
                "ORGANIZATION": "#94A3B8",
            }

            # Build NetworkX graph
            G = nx.Graph()
            valid_ids = set(nodes_df["NODE_ID"].tolist())
            for _, n in nodes_df.iterrows():
                G.add_node(
                    n["NODE_ID"],
                    label=(n["NAME"] or n["NODE_ID"]),
                    node_type=n["NODE_TYPE"] or "OTHER",
                )
            for _, e in edges.iterrows():
                if e["SRC_ID"] in valid_ids and e["DST_ID"] in valid_ids:
                    G.add_edge(
                        e["SRC_ID"], e["DST_ID"], edge_type=e["EDGE_TYPE"]
                    )

            if G.number_of_nodes() == 0:
                st.info("No nodes match the current filter.")
            else:
                dim = 3 if view_mode == "3D" else 2
                # Compute layout
                if layout_choice == "Kamada-Kawai":
                    try:
                        pos = nx.kamada_kawai_layout(G, dim=dim)
                    except Exception:
                        pos = nx.spring_layout(G, dim=dim, seed=42, k=0.6)
                elif layout_choice == "Spherical" and dim == 3:
                    # Project a spring layout onto a sphere shell for a clean 3D look
                    raw = nx.spring_layout(G, dim=3, seed=42, k=0.6)
                    import math
                    pos = {}
                    for k, (x, y, z) in raw.items():
                        norm = math.sqrt(x * x + y * y + z * z) or 1.0
                        pos[k] = (x / norm, y / norm, z / norm)
                else:
                    pos = nx.spring_layout(G, dim=dim, seed=42, k=0.6)

                # Edge traces
                edge_x, edge_y, edge_z = [], [], []
                edge_hover_x, edge_hover_y, edge_hover_z, edge_hover_text = (
                    [],
                    [],
                    [],
                    [],
                )
                for u, v, data in G.edges(data=True):
                    p0, p1 = pos[u], pos[v]
                    if dim == 3:
                        edge_x += [p0[0], p1[0], None]
                        edge_y += [p0[1], p1[1], None]
                        edge_z += [p0[2], p1[2], None]
                        edge_hover_x.append((p0[0] + p1[0]) / 2)
                        edge_hover_y.append((p0[1] + p1[1]) / 2)
                        edge_hover_z.append((p0[2] + p1[2]) / 2)
                    else:
                        edge_x += [p0[0], p1[0], None]
                        edge_y += [p0[1], p1[1], None]
                        edge_hover_x.append((p0[0] + p1[0]) / 2)
                        edge_hover_y.append((p0[1] + p1[1]) / 2)
                    edge_hover_text.append(
                        f"{G.nodes[u]['label']} ── {data.get('edge_type','?')} ── {G.nodes[v]['label']}"
                    )

                # Node arrays
                node_x, node_y, node_z = [], [], []
                node_color, node_size, node_label, node_hover, node_border = (
                    [],
                    [],
                    [],
                    [],
                    [],
                )
                for n_id, ndata in G.nodes(data=True):
                    p = pos[n_id]
                    node_x.append(p[0])
                    node_y.append(p[1])
                    if dim == 3:
                        node_z.append(p[2])
                    is_focal = n_id in focal_ids
                    deg = G.degree(n_id)
                    base_color = color_map.get(ndata["node_type"], "#94A3B8")
                    node_color.append(base_color)
                    # Size scales with degree; focal patient is much bigger.
                    if is_focal:
                        node_size.append(46)
                    else:
                        node_size.append(16 + min(deg, 8) * 2)
                    node_border.append("#FFFFFF" if is_focal else "#0B1220")
                    label_short = (ndata["label"] or n_id)[:24]
                    node_label.append(label_short)
                    node_hover.append(
                        f"<b>{ndata['label']}</b><br>"
                        f"Type: {ndata['node_type']}<br>"
                        f"Degree: {deg}<br>"
                        f"ID: {n_id}"
                    )

                fig = go.Figure()

                if dim == 3:
                    # Edges (brighter cyan)
                    fig.add_trace(
                        go.Scatter3d(
                            x=edge_x,
                            y=edge_y,
                            z=edge_z,
                            mode="lines",
                            line=dict(color="rgba(125,211,252,0.55)", width=3),
                            hoverinfo="none",
                            showlegend=False,
                        )
                    )
                    # Edge hover midpoints (invisible markers)
                    fig.add_trace(
                        go.Scatter3d(
                            x=edge_hover_x,
                            y=edge_hover_y,
                            z=edge_hover_z,
                            mode="markers",
                            marker=dict(size=4, color="rgba(0,0,0,0)"),
                            hoverinfo="text",
                            hovertext=edge_hover_text,
                            showlegend=False,
                        )
                    )
                    # Outer halo (soft glow) — same positions, larger, low opacity
                    fig.add_trace(
                        go.Scatter3d(
                            x=node_x,
                            y=node_y,
                            z=node_z,
                            mode="markers",
                            marker=dict(
                                size=[s * 2.2 for s in node_size],
                                color=node_color,
                                opacity=0.18,
                                line=dict(width=0),
                            ),
                            hoverinfo="skip",
                            showlegend=False,
                        )
                    )
                    # Inner halo
                    fig.add_trace(
                        go.Scatter3d(
                            x=node_x,
                            y=node_y,
                            z=node_z,
                            mode="markers",
                            marker=dict(
                                size=[s * 1.5 for s in node_size],
                                color=node_color,
                                opacity=0.32,
                                line=dict(width=0),
                            ),
                            hoverinfo="skip",
                            showlegend=False,
                        )
                    )
                    # Solid nodes
                    fig.add_trace(
                        go.Scatter3d(
                            x=node_x,
                            y=node_y,
                            z=node_z,
                            mode="markers+text" if show_labels else "markers",
                            text=node_label,
                            textposition="top center",
                            textfont=dict(color="#F1F5F9", size=12),
                            marker=dict(
                                size=node_size,
                                color=node_color,
                                opacity=1.0,
                                line=dict(width=2, color=node_border),
                            ),
                            hoverinfo="text",
                            hovertext=node_hover,
                            showlegend=False,
                        )
                    )

                    # Auto-spin: build camera frames + a Play button
                    import math as _math

                    n_frames = 60
                    radius = 1.8
                    frames = [
                        go.Frame(
                            name=f"f{i}",
                            layout=dict(
                                scene_camera=dict(
                                    eye=dict(
                                        x=radius * _math.cos(2 * _math.pi * i / n_frames),
                                        y=radius * _math.sin(2 * _math.pi * i / n_frames),
                                        z=0.6,
                                    )
                                )
                            ),
                        )
                        for i in range(n_frames)
                    ]
                    fig.frames = frames

                    fig.update_layout(
                        scene=dict(
                            xaxis=dict(
                                showbackground=False,
                                showgrid=False,
                                zeroline=False,
                                showticklabels=False,
                                title="",
                                visible=False,
                            ),
                            yaxis=dict(
                                showbackground=False,
                                showgrid=False,
                                zeroline=False,
                                showticklabels=False,
                                title="",
                                visible=False,
                            ),
                            zaxis=dict(
                                showbackground=False,
                                showgrid=False,
                                zeroline=False,
                                showticklabels=False,
                                title="",
                                visible=False,
                            ),
                            bgcolor="#05070D",
                            camera=dict(
                                eye=dict(x=1.8, y=0.0, z=0.6),
                                up=dict(x=0, y=0, z=1),
                            ),
                            aspectmode="cube",
                        ),
                        paper_bgcolor="#05070D",
                        plot_bgcolor="#05070D",
                        margin=dict(l=0, r=0, t=0, b=0),
                        height=1100,
                        updatemenus=[
                            dict(
                                type="buttons",
                                showactive=False,
                                x=0.02,
                                y=0.04,
                                xanchor="left",
                                yanchor="bottom",
                                bgcolor="rgba(15,23,42,0.85)",
                                bordercolor="#1E293B",
                                font=dict(color="#E2E8F0", size=12),
                                pad=dict(t=4, r=8, b=4, l=8),
                                buttons=[
                                    dict(
                                        label="▶  Spin",
                                        method="animate",
                                        args=[
                                            None,
                                            dict(
                                                frame=dict(duration=70, redraw=True),
                                                fromcurrent=True,
                                                transition=dict(duration=0),
                                                mode="immediate",
                                                loop=True,
                                            ),
                                        ],
                                    ),
                                    dict(
                                        label="❚❚  Pause",
                                        method="animate",
                                        args=[
                                            [None],
                                            dict(
                                                frame=dict(duration=0, redraw=False),
                                                mode="immediate",
                                                transition=dict(duration=0),
                                            ),
                                        ],
                                    ),
                                ],
                            )
                        ],
                    )
                else:
                    # 2D edges
                    fig.add_trace(
                        go.Scatter(
                            x=edge_x,
                            y=edge_y,
                            mode="lines",
                            line=dict(color="rgba(148,163,184,0.55)", width=1.5),
                            hoverinfo="none",
                            showlegend=False,
                        )
                    )
                    fig.add_trace(
                        go.Scatter(
                            x=edge_hover_x,
                            y=edge_hover_y,
                            mode="markers",
                            marker=dict(size=6, color="rgba(0,0,0,0)"),
                            hoverinfo="text",
                            hovertext=edge_hover_text,
                            showlegend=False,
                        )
                    )
                    fig.add_trace(
                        go.Scatter(
                            x=node_x,
                            y=node_y,
                            mode="markers+text" if show_labels else "markers",
                            text=node_label,
                            textposition="top center",
                            textfont=dict(color="#E2E8F0", size=11),
                            marker=dict(
                                size=[s * 0.9 for s in node_size],
                                color=node_color,
                                opacity=0.95,
                                line=dict(width=1.5, color=node_border),
                            ),
                            hoverinfo="text",
                            hovertext=node_hover,
                            showlegend=False,
                        )
                    )
                    fig.update_layout(
                        xaxis=dict(visible=False),
                        yaxis=dict(visible=False),
                        paper_bgcolor="#05070D",
                        plot_bgcolor="#05070D",
                        margin=dict(l=0, r=0, t=0, b=0),
                        height=1100,
                    )

                # Legend chip row (custom — Plotly legend grouped per node type)
                legend_html_parts = []
                present_types = sorted(
                    set(d["node_type"] for _, d in G.nodes(data=True))
                )
                for t in present_types:
                    c = color_map.get(t, "#94A3B8")
                    legend_html_parts.append(
                        f"<span style='display:inline-flex;align-items:center;"
                        f"gap:6px;padding:4px 10px;margin:3px;border-radius:999px;"
                        f"background:#0F172A;color:#E2E8F0;font-size:12px;"
                        f"border:1px solid #1E293B'>"
                        f"<span style='width:10px;height:10px;border-radius:50%;"
                        f"background:{c};display:inline-block'></span>{t}</span>"
                    )
                st.markdown(
                    "<div style='margin:6px 0 4px 0'>" + "".join(legend_html_parts) + "</div>",
                    unsafe_allow_html=True,
                )

                # Stats row
                s1, s2, s3, s4 = st.columns(4)
                s1.metric("Nodes", G.number_of_nodes())
                s2.metric("Edges", G.number_of_edges())
                s3.metric("Node types", len(present_types))
                avg_deg = (
                    sum(dict(G.degree()).values()) / G.number_of_nodes()
                    if G.number_of_nodes()
                    else 0
                )
                s4.metric("Avg degree", f"{avg_deg:.1f}")

                if dim == 3 and auto_spin:
                    # Render as standalone HTML with auto_play=True so the
                    # camera frames start spinning the moment the chart loads.
                    html = fig.to_html(
                        include_plotlyjs="cdn",
                        full_html=False,
                        auto_play=True,
                        config={"displaylogo": False, "responsive": True},
                    )
                    # Wrap with a dark background so any letterboxing matches the scene.
                    wrapped = (
                        "<div style='background:#05070D;border-radius:8px;"
                        "overflow:hidden'>" + html + "</div>"
                    )
                    st.components.v1.html(wrapped, height=1110, scrolling=False)
                else:
                    st.plotly_chart(
                        fig,
                        use_container_width=True,
                        config={"displaylogo": False},
                    )
        except ImportError as exc:
            st.warning(
                f"Required graph library not installed ({exc}). "
                "Install with: `pip install plotly networkx scipy`. "
                "Showing edge table instead."
            )
            st.dataframe(edges, use_container_width=True)
        except Exception as exc:  # noqa: BLE001
            st.error(f"Graph render failed: {exc}")
            with st.expander("Edges (fallback)"):
                st.dataframe(edges, use_container_width=True)

        with st.expander("Raw edges"):
            st.dataframe(edges, hide_index=True, use_container_width=True)

# --------------------------- Polymorphic / Ontology ------------------------

with tab_onto:
    st.subheader("Polymorphic ontology view")
    st.caption(
        "Queries against the abstract VW_ONT_* views — `Person` and "
        "`ClinicalEvent` span multiple concrete types via the ontology metadata."
    )

    cA, cB = st.columns(2)
    with cA:
        st.markdown("##### Persons connected to this patient")
        persons = q(
            f"""
            WITH neighbour_ids AS (
                SELECT DST_ID AS ID FROM {DATABASE}.{SCHEMA}.KG_EDGE WHERE SRC_ID = ?
                UNION
                SELECT SRC_ID AS ID FROM {DATABASE}.{SCHEMA}.KG_EDGE WHERE DST_ID = ?
            )
            SELECT p.SUBTYPE, p.NAME, p.NODE_ID
            FROM {DATABASE}.{SCHEMA}.VW_ONT_PERSON p
            JOIN neighbour_ids n ON p.NODE_ID = n.ID
            ORDER BY p.SUBTYPE, p.NAME
            """,
            params=[patient_id, patient_id],
        )
        st.dataframe(persons, hide_index=True, use_container_width=True)

    with cB:
        st.markdown("##### All clinical events for this patient (any subtype)")
        events = q(
            f"""
            WITH patient_encounters AS (
                SELECT ENCOUNTER_ID FROM {DATABASE}.{SCHEMA}.V_HAS_ENCOUNTER
                WHERE PATIENT_ID = ?
            ),
            event_ids AS (
                SELECT ENCOUNTER_ID AS ID FROM patient_encounters
                UNION
                SELECT DIAGNOSIS_ID FROM {DATABASE}.{SCHEMA}.V_DIAGNOSED_WITH
                WHERE ENCOUNTER_ID IN (SELECT ENCOUNTER_ID FROM patient_encounters)
                UNION
                SELECT PROCEDURE_ID FROM {DATABASE}.{SCHEMA}.V_UNDERWENT
                WHERE ENCOUNTER_ID IN (SELECT ENCOUNTER_ID FROM patient_encounters)
                UNION
                SELECT LAB_RESULT_ID FROM {DATABASE}.{SCHEMA}.V_HAS_LAB
                WHERE ENCOUNTER_ID IN (SELECT ENCOUNTER_ID FROM patient_encounters)
            )
            SELECT ce.SUBTYPE, ce.NAME, ce.EVENT_DATE
            FROM {DATABASE}.{SCHEMA}.VW_ONT_CLINICAL_EVENT ce
            JOIN event_ids e ON ce.NODE_ID = e.ID
            ORDER BY ce.EVENT_DATE DESC
            """,
            params=[patient_id],
        )
        st.dataframe(events, hide_index=True, use_container_width=True)

    st.markdown("##### Cohort-level breakdown by subtype (entire dataset)")
    breakdown = q(
        f"""
        SELECT 'Person'         AS ABSTRACT_CLASS, SUBTYPE, COUNT(*) AS N
        FROM {DATABASE}.{SCHEMA}.VW_ONT_PERSON GROUP BY SUBTYPE
        UNION ALL
        SELECT 'ClinicalEvent',  SUBTYPE, COUNT(*) FROM {DATABASE}.{SCHEMA}.VW_ONT_CLINICAL_EVENT GROUP BY SUBTYPE
        UNION ALL
        SELECT 'Therapeutic',    SUBTYPE, COUNT(*) FROM {DATABASE}.{SCHEMA}.VW_ONT_THERAPEUTIC GROUP BY SUBTYPE
        UNION ALL
        SELECT 'Organization',   SUBTYPE, COUNT(*) FROM {DATABASE}.{SCHEMA}.VW_ONT_ORGANIZATION GROUP BY SUBTYPE
        ORDER BY ABSTRACT_CLASS, SUBTYPE
        """
    )
    bar = (
        alt.Chart(breakdown)
        .mark_bar()
        .encode(
            x=alt.X("N:Q", title="Count"),
            y=alt.Y("SUBTYPE:N", sort="-x"),
            color=alt.Color("ABSTRACT_CLASS:N", legend=alt.Legend(orient="bottom")),
            tooltip=["ABSTRACT_CLASS", "SUBTYPE", "N"],
        )
        .properties(height=320)
    )
    st.altair_chart(bar, use_container_width=True)

# --------------------------- Cortex Analyst chat ---------------------------

with tab_chat:
    st.subheader("Ask Cortex Analyst")
    st.caption(
        "Natural-language questions are sent to the Cortex Analyst REST API "
        "with the **ontology** semantic model as context."
    )

    if "analyst_history" not in st.session_state:
        st.session_state.analyst_history = []

    for msg in st.session_state.analyst_history:
        with st.chat_message(msg["role"]):
            st.markdown(msg["text"])
            if msg.get("sql"):
                st.code(msg["sql"], language="sql")
            if msg.get("df") is not None:
                st.dataframe(msg["df"], use_container_width=True)

    user_q = st.chat_input(
        f"Ask about {patient_name} or the cohort (e.g. 'how many clinical events did this patient have last year?')"
    )

    def call_cortex_analyst(question: str) -> dict:
        """Call the Cortex Analyst REST endpoint via the connector's auth."""
        sf_conn = conn._conn
        host = sf_conn.host
        token = sf_conn.rest.token

        import requests

        url = f"https://{host}/api/v2/cortex/analyst/message"
        payload = {
            "messages": [
                {
                    "role": "user",
                    "content": [{"type": "text", "text": question}],
                }
            ],
            "semantic_model_file": ONTOLOGY_MODEL_STAGE_PATH,
        }
        headers = {
            "Authorization": f'Snowflake Token="{token}"',
            "Content-Type": "application/json",
            "Accept": "application/json",
            "X-Snowflake-Authorization-Token-Type": "OAUTH",
        }
        r = requests.post(url, headers=headers, json=payload, timeout=60)
        r.raise_for_status()
        return r.json()

    if user_q:
        st.session_state.analyst_history.append({"role": "user", "text": user_q})
        with st.chat_message("user"):
            st.markdown(user_q)

        with st.chat_message("assistant"):
            try:
                resp = call_cortex_analyst(user_q)
                msg = resp.get("message", {})
                content = msg.get("content", [])
                text_parts = [c["text"] for c in content if c.get("type") == "text"]
                sql_parts = [c["statement"] for c in content if c.get("type") == "sql"]
                explanation = "\n\n".join(text_parts) or "(no text returned)"
                st.markdown(explanation)
                df = None
                sql_text = None
                if sql_parts:
                    sql_text = sql_parts[0]
                    st.code(sql_text, language="sql")
                    try:
                        df = conn.query(sql_text, ttl=0)
                        st.dataframe(df, use_container_width=True)
                    except Exception as exc:  # noqa: BLE001
                        st.error(f"Failed to execute generated SQL: {exc}")
                st.session_state.analyst_history.append(
                    {
                        "role": "assistant",
                        "text": explanation,
                        "sql": sql_text,
                        "df": df,
                    }
                )
            except Exception as exc:  # noqa: BLE001
                st.error(f"Cortex Analyst call failed: {exc}")
                st.caption(
                    "Make sure the semantic models are PUT to "
                    f"`{ONTOLOGY_MODEL_STAGE_PATH}` and your role has Cortex Analyst access."
                )
