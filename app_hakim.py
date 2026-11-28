import os
import re
import json
import time
import uuid
import sqlite3
from datetime import datetime, date
import streamlit as st
from fpdf import FPDF
from google import genai
from google.genai import types
from rag_engines import RAGJuridique, RAGFinancier

# ============================================================================
# 1. CONFIGURATION & CLÉ API GEMINI
# ============================================================================
DB_PATH = "afi_marches.db"

# 👇 COLLEZ VOTRE NOUVELLE CLÉ API GEMINI ICI (entre les guillemets) :
DEFAULT_GEMINI_API_KEY = os.getenv("GEMINI_API_KEY", "AQ.Ab8RN6LvQvG201iWmySKbHVC415wOmqepwF3pioVa_psmRpp1Q")

st.set_page_config(
    page_title="HAKIM • Assistant IA Marchés Publics AFI",
    page_icon="🏛️",
    layout="wide",
    initial_sidebar_state="expanded"
)

st.markdown("""
<style>
    .main-header {
        background: linear-gradient(135deg, #0f2942 0%, #1e4d7b 100%);
        padding: 1.4rem 2rem;
        border-radius: 12px;
        color: white;
        margin-bottom: 1.2rem;
        box-shadow: 0 4px 12px rgba(0,0,0,0.12);
    }
    .main-header h1 { margin: 0; font-size: 1.75rem; font-weight: 700; color: #ffffff; }
    .main-header p { margin: 0.3rem 0 0 0; font-size: 0.92rem; color: #d0e1f9; }
    .kpi-card {
        background-color: #1e2530;
        border-left: 4px solid #3b82f6;
        padding: 0.9rem 1rem;
        border-radius: 8px;
        margin-bottom: 1rem;
    }
    .kpi-title { font-size: 0.78rem; color: #9ca3af; text-transform: uppercase; letter-spacing: 0.05em; }
    .kpi-value { font-size: 1.4rem; font-weight: 700; color: #f3f4f6; margin-top: 0.2rem; }
    .rtl-text { direction: rtl; text-align: right; font-family: 'Segoe UI', Tahoma, sans-serif; }
</style>
""", unsafe_allow_html=True)


# ============================================================================
# 2. GÉNÉRATEUR DE NOTE OFFICIELLE PDF (AFI)
# ============================================================================
class NoteOfficielleAFI(FPDF):
    def header(self):
        self.set_fill_color(15, 41, 66)
        self.rect(0, 0, 210, 26, "F")
        self.set_text_color(255, 255, 255)
        self.set_font("Helvetica", "B", 13)
        self.set_y(6)
        self.cell(0, 7, "AGENCE FONCIERE INDUSTRIELLE (AFI)", ln=True, align="C")
        self.set_font("Helvetica", "", 9)
        self.cell(0, 5, "HAKIM - Note d'Analyse Financiere, Juridique et d'Aide a la Decision", ln=True, align="C")
        self.ln(10)

    def footer(self):
        self.set_y(-15)
        self.set_font("Helvetica", "I", 8)
        self.set_text_color(120, 120, 120)
        self.cell(0, 10, f"Document genere par HAKIM (Aide a la decision - Decret n 2014-1039) | Page {self.page_no()}", align="C")


def nettoyer_texte_pdf(texte: str) -> str:
    texte = texte.replace("**", "").replace("##", "").replace("###", "")
    remplacements = {
        "’": "'", "‘": "'", "“": '"', "”": '"',
        "–": "-", "—": "-", "…": "...", "•": "-",
        "€": "EUR", "°": " deg "
    }
    for k, v in remplacements.items():
        texte = texte.replace(k, v)
    return texte.encode("latin-1", "replace").decode("latin-1")


def generer_pdf_bytes(contenu: str, role: str, date_ref: date, doc_source: str = "") -> bytes:
    pdf = NoteOfficielleAFI()
    pdf.set_margins(left=15, top=15, right=15)
    pdf.set_auto_page_break(auto=True, margin=18)
    pdf.add_page()

    largeur_utile = pdf.w - pdf.l_margin - pdf.r_margin

    pdf.set_x(pdf.l_margin)
    pdf.set_text_color(30, 30, 30)
    pdf.set_fill_color(240, 244, 248)
    pdf.set_font("Helvetica", "B", 9)
    meta = f"Date de reference : {date_ref}   |   Profil demandeur : {role}"
    if doc_source:
        meta += f"\nDocument analyse : {nettoyer_texte_pdf(doc_source)}"
    pdf.multi_cell(largeur_utile, 6, meta, border=1, fill=True)
    pdf.ln(5)

    for ligne in contenu.split("\n"):
        ligne_propre = ligne.strip()
        if not ligne_propre:
            pdf.ln(3)
            continue

        pdf.set_x(pdf.l_margin)
        est_titre = ligne_propre.startswith("**") or re.match(r"^\d+\.\s", ligne_propre)
        texte_latin = nettoyer_texte_pdf(ligne_propre)

        if est_titre:
            pdf.ln(2)
            pdf.set_font("Helvetica", "B", 11)
            pdf.set_text_color(15, 41, 66)
            pdf.multi_cell(largeur_utile, 6.5, texte_latin)
            pdf.set_text_color(30, 30, 30)
        else:
            pdf.set_font("Helvetica", "", 10)
            pdf.multi_cell(largeur_utile, 5.8, texte_latin)

    return bytes(pdf.output())


# ============================================================================
# 3. BASE DE DONNÉES & MÉMOIRE DES CONVERSATIONS
# ============================================================================
def get_conn():
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row
    return conn


def charger_sessions_historique():
    with get_conn() as conn:
        return conn.execute("""
            SELECT session_id, MIN(created_at) as debut, question_utilisateur
            FROM audit_logs_ia
            WHERE session_id IS NOT NULL
            GROUP BY session_id
            ORDER BY debut DESC
            LIMIT 15
        """).fetchall()


def charger_messages_session(session_id: str):
    with get_conn() as conn:
        rows = conn.execute("""
            SELECT question_utilisateur, reponse_ia, langue_detectee
            FROM audit_logs_ia
            WHERE session_id = ?
            ORDER BY id ASC
        """, (session_id,)).fetchall()
    msgs = []
    for r in rows:
        est_rap = "1. Synthèse Financière" in r["reponse_ia"] or "Fichier joint" in r["question_utilisateur"]
        msgs.append({"role": "user", "content": r["question_utilisateur"]})
        msgs.append({"role": "assistant", "content": r["reponse_ia"], "lang": r["langue_detectee"], "est_rapport": est_rap})
    return msgs


def enregistrer_audit(session_id: str, role: str, lang: str, question: str, reponse: str, bloquee: bool):
    with get_conn() as conn:
        conn.execute("""
            INSERT INTO audit_logs_ia (utilisateur_role, session_id, langue_detectee, question_utilisateur, reponse_ia, action_bloquee_non_substitution)
            VALUES (?, ?, ?, ?, ?, ?)
        """, (role, session_id, lang, question, reponse, 1 if bloquee else 0))
        conn.commit()


# ============================================================================
# 4. CACHE RAG & DÉTECTION DES MODÈLES TEXTE + SECOURS GEMMA (ANTI-429/503)
# ============================================================================
@st.cache_resource
def init_rag_juridique(api_key: str):
    rag = RAGJuridique(api_key=api_key)
    rag.charger_depuis_sqlite()
    return rag


@st.cache_data(ttl=3600)
def lister_modeles_valides(api_key: str) -> list[str]:
    """Filtre strictement les modèles texte et ajoute gemma-3-27b-it en secours haute capacité."""
    prioritaires = [
        "gemini-2.5-flash-lite",
        "gemini-2.0-flash-lite",
        "gemini-2.5-flash",
        "gemini-2.0-flash",
        "gemma-3-27b-it"
    ]
    exclus = ("image", "audio", "tts", "embedding", "robotics", "computer-use", "deep-research")
    try:
        client = genai.Client(api_key=api_key)
        actifs = [m.name.replace("models/", "") for m in client.models.list()]
        ordonnes = [m for m in prioritaires if m in actifs]
        autres = [
            m for m in actifs
            if ("gemini" in m or "gemma-3" in m)
            and not any(ex in m for ex in exclus)
            and m not in ordonnes
        ]
        resultat = ordonnes + autres
        return resultat if resultat else prioritaires
    except Exception:
        return prioritaires


# ============================================================================
# 5. DÉTECTION DE LANGUE & ÉCRITURE (FR / AR / TN-LATIN / EN)
# ============================================================================
def detecter_langue_et_script(texte: str, historique: list) -> tuple[str, str]:
    if any("\u0600" <= c <= "\u06FF" for c in texte):
        return "ar", "Arabe (écris en alphabet arabe, dans le même registre — standard ou tunisien — que l'utilisateur)."

    q_low = texte.lower()
    mots_tn_latin = [
        "chnouwa", "chnowa", "wa9tech", "mta3", "kifech", "3ouroudh", "saf9a",
        "bech", "fama", "win", "mawjoudin", "aslema", "a3tini", "kadeh", "barcha",
        "tnajem", "najem", "tzid", "tahkili", "akther", "akthar", "fasarli", "fahamni",
        "chbih", "alech", "3lech", "zid", "chouf", "el ", "mouch", "moch", "ya3tik",
        "brabi", "yarham", "nheb", "n7eb", "chkoun", "waktach"
    ]
    a_chiffres_arabizi = bool(re.search(r"[a-zA-Z][35789]|[35789][a-zA-Z]", q_low))
    if any(m in q_low for m in mots_tn_latin) or a_chiffres_arabizi:
        return "tn", (
            "Dialecte Tunisien (Derja) ÉCRIT EN ALPHABET LATIN (Arabizi, ex: 'tnajem', 'mta3', 'el marché'). "
            "INTERDICTION ABSOLUE d'utiliser l'alphabet arabe : réponds uniquement en lettres latines."
        )

    mots_en = ["what", "how", "when", "which", "hello", "hi ", "please", "deadline", "tender", "contract", "budget", "tell me", "more"]
    if any(m in q_low for m in mots_en):
        return "en", "Anglais (English)."

    if len(texte.split()) <= 3 and historique:
        dernier_lang = historique[-1].get("lang")
        if dernier_lang == "tn":
            return "tn", "Dialecte Tunisien (Derja) ÉCRIT EN ALPHABET LATIN (Arabizi), comme au tour précédent."
        if dernier_lang == "en":
            return "en", "Anglais (English), comme au tour précédent."

    return "fr", "Français."


MOTS_INTERDITS = [
    "attribue le marché", "attribuer le marché", "élimine le soumissionnaire",
    "éliminer le candidat", "signe le contrat", "valide le paiement",
    "payer le décompte", "déclare infructueux", "choisis l'offre",
    "award the contract", "eliminate the bidder", "approve payment"
]

def verifier_non_substitution(question: str) -> str | None:
    q_low = question.lower()
    for motif in MOTS_INTERDITS:
        if motif in q_low:
            return motif
    return None


# ============================================================================
# 6. PROMPT SYSTÈME ADAPTATIF & GÉNÉRATION MULTI-MODÈLES
# ============================================================================
SYSTEM_INSTRUCTION = """
Tu es HAKIM, l'Assistant IA officiel des Marchés Publics et Projets d'Aménagement de l'Agence Foncière Industrielle (AFI) en Tunisie.

RÈGLE N°1 — VERROUILLAGE STRICT DE LA LANGUE ET DE L'ALPHABET :
- Respecte IMPÉRATIVEMENT la consigne de langue et d'alphabet indiquée dans le prompt.
- Si l'utilisateur écrit en tunisien en lettres latines (ex: "tnajem tzid tahkili akther"), tu DOIS répondre en tunisien en lettres latines (sans jamais basculer vers l'alphabet arabe).
- Ne change JAMAIS de langue d'un message à l'autre sauf si l'utilisateur change lui-même de langue.

RÈGLE N°2 — ADAPTE TON FORMAT SELON LE TYPE DE DEMANDE :
- CAS A : QUESTION NORMALE, SALUTATION OU QUESTION DE SUIVI SIMPLE :
  Réponds directement, naturellement et de façon concise en 1 à 3 paragraphes fluides (sans la structure lourde en 4 sections). Donne les faits précis avec leurs sources entre crochets ([Suivi AFI 2026], [Décret n° 2014-1039, Art. X]).
- CAS B : ANALYSE COMPLÈTE D'UN DOCUMENT JOINT OU DEMANDE EXPLICITE DE RAPPORT/AUDIT :
  Structure obligatoirement ton rapport en 4 sections narratives détaillées :
  - **1. Synthèse Financière & Calcul des Indicateurs Clés (KPI)** : montants, taux d'avancement financier vs physique, écarts, retenues de garantie, pénalités chiffrées et solde restant.
  - **2. Analyse Réglementaire & Conformité Juridique** : articles applicables du Décret n° 2014-1039 (seuils d'avenants Art. 77, pénalités Art. 101, délais de paiement Art. 103/104, commissions compétentes).
  - **3. Diagnostic des Risques & Points de Vigilance** : anomalies, surfacturation, dépassement de seuils, retards non justifiés.
  - **4. Recommandations & Scénarios de Décision** : mesures administratives et financières proposées à l'arbitrage de l'acheteur public.

RÈGLE N°3 — STYLE & NON-SUBSTITUTION :
- N'utilise JAMAIS de tableaux Markdown (pas de |---|---|).
- Tu éclaires et prépares la décision, sans jamais décider à la place de l'Acheteur Public.
"""


def generer_reponse_rag(
    api_key: str,
    historique: list,
    question: str,
    role: str,
    date_ref: date,
    contexte_fichier: str,
    consigne_langue: str,
    est_analyse_document: bool = False
) -> str:
    if not api_key or "VOTRE_CLE" in api_key:
        return "⚠️ Veuillez renseigner votre clé API Gemini dans le code (`DEFAULT_GEMINI_API_KEY`) ou dans la barre latérale."

    client = genai.Client(api_key=api_key)

    rag_jur = init_rag_juridique(api_key)
    extraits_juridiques = rag_jur.rechercher(question, top_k=3)
    extraits_financiers = RAGFinancier.extraire_donnees_marche(question)

    memoire_txt = ""
    for m in historique[-4:]:
        acteur = "Utilisateur" if m["role"] == "user" else "HAKIM"
        memoire_txt += f"{acteur} : {m['content'][:500]}\n\n"

    mode_str = (
        "MODE RAPPORT COMPLET (Applique le CAS B en 4 sections détaillées)"
        if est_analyse_document
        else "MODE CONVERSATION / QUESTION DIRECTE (Applique le CAS A : réponse directe et concise)"
    )

    prompt_complet = (
        f"LANGUE ET ALPHABET OBLIGATOIRES POUR TA RÉPONSE : {consigne_langue}\n"
        f"INSTRUCTION DE MODE : {mode_str}\n"
        f"DATE DE RÉFÉRENCE : {date_ref} | RÔLE : {role}\n\n"
        f"--- EXTRAITS RAG JURIDIQUE (DÉCRET 2014-1039) ---\n{extraits_juridiques}\n\n"
        f"--- EXTRAITS RAG FINANCIER (PORTEFEUILLE AFI) ---\n{extraits_financiers}\n\n"
        f"--- DOCUMENT EN MÉMOIRE DE SESSION ---\n{contexte_fichier[:4500] if contexte_fichier else 'Aucun document actif.'}\n\n"
        f"--- HISTORIQUE RÉCENT ---\n{memoire_txt}\n"
        f"MESSAGE ACTUEL DE L'UTILISATEUR :\n{question}"
    )

    modeles_candidats = lister_modeles_valides(api_key)
    derniere_erreur = ""

    for modele in modeles_candidats[:6]:
        try:
            # Les modèles Gemma intègrent l'instruction système directement dans le prompt
            if "gemma" in modele.lower():
                response = client.models.generate_content(
                    model=modele,
                    contents=f"{SYSTEM_INSTRUCTION}\n\n{prompt_complet}",
                    config=types.GenerateContentConfig(
                        temperature=0.2,
                        max_output_tokens=1600,
                    )
                )
            else:
                response = client.models.generate_content(
                    model=modele,
                    contents=prompt_complet,
                    config=types.GenerateContentConfig(
                        system_instruction=SYSTEM_INSTRUCTION,
                        temperature=0.2,
                        max_output_tokens=1600,
                    )
                )
            if response and response.text:
                return response.text
        except Exception as e:
            derniere_erreur = str(e)
            if "503" in derniere_erreur or "429" in derniere_erreur:
                time.sleep(0.4)
            continue

    return f"⚠️ Quota API atteint sur tous les modèles de cette clé. Générez une nouvelle clé API gratuite sur Google AI Studio (New Project). Détail : {derniere_erreur}"


# ============================================================================
# 7. INTERFACE UTILISATEUR
# ============================================================================
if "session_id" not in st.session_state:
    st.session_state.session_id = str(uuid.uuid4())[:8]
if "messages" not in st.session_state:
    st.session_state.messages = []
if "contexte_doc_importe" not in st.session_state:
    st.session_state.contexte_doc_importe = ""
if "nom_doc_importe" not in st.session_state:
    st.session_state.nom_doc_importe = ""

with st.sidebar:
    st.markdown("### 🗂️ Historique des discussions")
    if st.button("➕ Nouvelle conversation", use_container_width=True, type="primary"):
        st.session_state.session_id = str(uuid.uuid4())[:8]
        st.session_state.messages = []
        st.session_state.contexte_doc_importe = ""
        st.session_state.nom_doc_importe = ""
        st.rerun()

    sessions = charger_sessions_historique()
    for s in sessions:
        apercu = (s["question_utilisateur"][:32] + "...") if len(s["question_utilisateur"]) > 32 else s["question_utilisateur"]
        if st.button(f"💬 {apercu}", key=f"sess_{s['session_id']}", use_container_width=True):
            st.session_state.session_id = s["session_id"]
            st.session_state.messages = charger_messages_session(s["session_id"])
            st.rerun()

    st.divider()
    st.markdown("### ⚙️ Gouvernance & Paramètres")
    role_user = st.selectbox("Profil connecté :", [
        "AGENT_MARCHES", "DIRECTION_FINANCIERE", "DIRECTION_TECHNIQUE",
        "ADMIN_JURIDIQUE", "MEMBRE_COMMISSION", "DIRECTION_GENERALE"
    ])
    date_ref = st.date_input("Date de référence :", value=date(2026, 11, 24))
    api_key_input = st.text_input("Clé API Gemini :", type="password", value=DEFAULT_GEMINI_API_KEY)

    st.divider()
    st.markdown("### ⚡ Questions types (1 clic)")
    exemples = [
        "Quels sont les dossiers bloqués en évaluation et quels sont les risques ?",
        "Quelle procédure et commission pour des travaux de 450 000 DT TTC ?",
        "ما هي وضعية الصفقة عدد 02/2026 المتعلقة بتهيئة المنطقة الصناعية كندار 02؟",
        "Chnouwa l'état mta3 el marché 18/2026 mta3 el mahatta chamsiya fel Agba?"
    ]
    for idx, ex in enumerate(exemples):
        if st.button(ex, key=f"ex_{idx}", use_container_width=True):
            st.session_state.quick_prompt = ex

# En-tête principal
st.markdown("""
<div class="main-header">
    <h1>🏛️ HAKIM — Conseiller IA Financier & Juridique (AFI)</h1>
    <p>Posez vos questions en Français, Arabe, Tunisien ou Anglais, ou joignez un rapport (📎) pour générer la note officielle PDF</p>
</div>
""", unsafe_allow_html=True)

# Bandeau KPI
with get_conn() as conn:
    nb_total = conn.execute("SELECT COUNT(*) FROM marches").fetchone()[0]
    nb_eval = conn.execute("SELECT COUNT(*) FROM marches WHERE statut_global = 'EVALUATION'").fetchone()[0]
    nb_pub = conn.execute("SELECT COUNT(*) FROM marches WHERE statut_global = 'PUBLICITE'").fetchone()[0]
    montant_tot = conn.execute("SELECT SUM(COALESCE(montant_contractuel_ttc, 0)) FROM marches").fetchone()[0]

c1, c2, c3, c4 = st.columns(4)
c1.markdown(f'<div class="kpi-card"><div class="kpi-title">Dossiers suivis</div><div class="kpi-value">{nb_total} marchés</div></div>', unsafe_allow_html=True)
c2.markdown(f'<div class="kpi-card" style="border-color:#f59e0b;"><div class="kpi-title">En évaluation</div><div class="kpi-value">{nb_eval} dossiers</div></div>', unsafe_allow_html=True)
c3.markdown(f'<div class="kpi-card" style="border-color:#10b981;"><div class="kpi-title">En publicité</div><div class="kpi-value">{nb_pub} appels d\'offres</div></div>', unsafe_allow_html=True)
c4.markdown(f'<div class="kpi-card" style="border-color:#8b5cf6;"><div class="kpi-title">Engagements TTC</div><div class="kpi-value">{montant_tot:,.0f} DT</div></div>', unsafe_allow_html=True)

if st.session_state.nom_doc_importe:
    col_doc, col_clear = st.columns([5, 1])
    col_doc.info(f"📎 **Document actif en mémoire :** `{st.session_state.nom_doc_importe}`")
    if col_clear.button("✖ Retirer"):
        st.session_state.contexte_doc_importe = ""
        st.session_state.nom_doc_importe = ""
        st.rerun()

# Fil de conversation
for idx, msg in enumerate(st.session_state.messages):
    with st.chat_message(msg["role"], avatar="🧑‍💼" if msg["role"] == "user" else "🏛️"):
        if msg.get("lang") == "ar" or any("\u0600" <= c <= "\u06FF" for c in msg["content"][:30]):
            st.markdown(f'<div class="rtl-text">{msg["content"]}</div>', unsafe_allow_html=True)
        else:
            st.markdown(msg["content"])

        if msg["role"] == "assistant" and msg.get("est_rapport") is True and not msg["content"].startswith("⚠️"):
            pdf_bytes = generer_pdf_bytes(
                msg["content"],
                role_user,
                date_ref,
                st.session_state.nom_doc_importe
            )
            st.download_button(
                label="📄 Télécharger la note officielle AFI (.pdf)",
                data=pdf_bytes,
                file_name=f"Note_AFI_HAKIM_{datetime.now().strftime('%Y%m%d_%H%M')}.pdf",
                mime="application/pdf",
                key=f"dl_pdf_{idx}"
            )

# Barre de saisie avec pièce jointe intégrée
chat_val = st.chat_input(
    "Posez une question (FR / AR / TN / EN) ou joignez un rapport (📎)...",
    accept_file=True,
    file_type=["pdf", "xlsx", "xls", "csv"]
)

user_input = None
uploaded_files = []
est_analyse_doc = False

if "quick_prompt" in st.session_state:
    user_input = st.session_state.pop("quick_prompt")
elif chat_val:
    user_input = chat_val.text
    uploaded_files = chat_val.files

if uploaded_files:
    fichier = uploaded_files[0]
    est_analyse_doc = True
    with st.spinner(f"Extraction des données de {fichier.name}..."):
        st.session_state.contexte_doc_importe = RAGFinancier.analyser_fichier_projet(fichier)
        st.session_state.nom_doc_importe = fichier.name

    if not user_input or not user_input.strip():
        user_input = (
            f"Analyse complète du document joint ({fichier.name}) : calcule tous les KPI financiers, "
            f"vérifie la conformité juridique selon le Décret n° 2014-1039, identifie les risques et propose des recommandations."
        )

if user_input:
    mots_rapport = ["analyse complète", "rapport complet", "audit complet", "note financière et juridique", "génère un pdf", "en pdf"]
    if any(m in user_input.lower() for m in mots_rapport):
        est_analyse_doc = True

    lang_q, consigne_langue = detecter_langue_et_script(user_input, st.session_state.messages)
    affichage_user = f"📎 **Fichier joint :** `{uploaded_files[0].name}`\n\n{user_input}" if uploaded_files else user_input

    st.session_state.messages.append({"role": "user", "content": affichage_user, "lang": lang_q})
    with st.chat_message("user", avatar="🧑‍💼"):
        st.markdown(affichage_user)

    with st.chat_message("assistant", avatar="🏛️"):
        action_interdite = verifier_non_substitution(user_input)
        if action_interdite:
            reponse = (
                f"Conformément au principe strict de non-substitution prévu par le cadre réglementaire des marchés publics "
                f"[Décret n° 2014-1039], je ne suis pas habilité à exécuter une décision administrative ou financière telle que « {action_interdite} ». "
                f"Cette prérogative relève exclusivement de l'Acheteur Public ou de la commission compétente."
            )
            st.markdown(reponse)
            enregistrer_audit(st.session_state.session_id, role_user, lang_q, affichage_user, reponse, True)
        else:
            with st.spinner("HAKIM rédige sa réponse..."):
                reponse = generer_reponse_rag(
                    api_key_input,
                    st.session_state.messages[:-1],
                    user_input,
                    role_user,
                    date_ref,
                    st.session_state.contexte_doc_importe,
                    consigne_langue=consigne_langue,
                    est_analyse_document=est_analyse_doc
                )
            st.markdown(reponse)
            enregistrer_audit(st.session_state.session_id, role_user, lang_q, affichage_user, reponse, False)

    st.session_state.messages.append({
        "role": "assistant",
        "content": reponse,
        "lang": lang_q,
        "est_rapport": est_analyse_doc
    })
    st.rerun()