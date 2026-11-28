import sqlite3
import pandas as pd
import numpy as np
from pypdf import PdfReader
from google import genai

DB_PATH = "afi_marches.db"


# ============================================================================
# 1. RAG JURIDIQUE (Recherche ciblée dans les textes & PDF réglementaires)
# ============================================================================
class RAGJuridique:
    def __init__(self, api_key: str):
        self.client = genai.Client(api_key=api_key)
        self.chunks = []  # Liste de dicts: {"source": ..., "texte": ..., "vecteur": ...}

    def charger_depuis_sqlite(self):
        """Indexe les articles juridiques de la base locale."""
        conn = sqlite3.connect(DB_PATH)
        rows = conn.execute("SELECT numero_article, theme, contenu_fr FROM articles_juridiques").fetchall()
        conn.close()
        for num, theme, contenu in rows:
            texte = f"{num} ({theme}) : {contenu}"
            self.chunks.append({"source": f"Décret 2014-1039 - {num}", "texte": texte, "vecteur": None})

    def ajouter_pdf_juridique(self, fichier_pdf, nom_source: str):
        """Découpe un PDF réglementaire (ex: CCAG, Décret) en paragraphes indexables."""
        reader = PdfReader(fichier_pdf)
        for i, page in enumerate(reader.pages):
            txt = page.extract_text() or ""
            for bloc in [txt[j:j+1000] for j in range(0, len(txt), 900)]:
                if len(bloc.strip()) > 50:
                    self.chunks.append({"source": f"{nom_source} (p.{i+1})", "texte": bloc.strip(), "vecteur": None})

    def rechercher(self, question: str, top_k: int = 3) -> str:
        """Retourne uniquement les passages juridiques les plus pertinents."""
        mots = [m.lower() for m in question.split() if len(m) > 3]
        scores = []
        for c in self.chunks:
            score = sum(1 for m in mots if m in c["texte"].lower())
            scores.append((score, c))
        scores.sort(key=lambda x: x[0], reverse=True)
        meilleurs = [item[1] for item in scores[:top_k] if item[0] > 0]
        if not meilleurs:
            meilleurs = [item[1] for item in scores[:2]]
        return "\n".join([f"- [{m['source']}] {m['texte']}" for m in meilleurs])


# ============================================================================
# 2. RAG FINANCIER (Extraction ciblée + Calculs KPI déterministes)
# ============================================================================
class RAGFinancier:
    @staticmethod
    def extraire_donnees_marche(question: str) -> str:
        """Ne charge que les marchés mentionnés ou pertinents + les KPI globaux."""
        conn = sqlite3.connect(DB_PATH)
        df = pd.read_sql_query("SELECT * FROM marches", conn)
        tranches = pd.read_sql_query("SELECT * FROM marche_tranches", conn)
        conn.close()

        # Résumé global léger
        kpi_globaux = (
            f"Portefeuille AFI : {len(df)} marchés | "
            f"Total engagé : {df['montant_contractuel_ttc'].fillna(0).sum():,.2f} DT | "
            f"En évaluation : {len(df[df['statut_global']=='EVALUATION'])} | "
            f"En publicité : {len(df[df['statut_global']=='PUBLICITE'])}"
        )

        # Filtrage ciblé sur la référence (ex: 01/2025, 11/2026) ou mots-clés
        mots = [m.lower() for m in question.split() if len(m) > 2]
        mask = df.apply(lambda r: any(m in str(r.values).lower() for m in mots), axis=1)
        df_cible = df[mask].head(5)  # Maximum 5 dossiers pour garantir la rapidité

        if df_cible.empty:
            df_cible = df[df["statut_global"].isin(["EVALUATION", "PUBLICITE"])].head(5)

        details = []
        for _, row in df_cible.iterrows():
            lots = tranches[tranches["marche_id"] == row["id"]]
            lots_txt = f" | Lots: {lots[['libelle', 'titulaire', 'montant_ttc', 'statut']].to_dict('records')}" if not lots.empty else ""
            details.append(
                f"Réf {row['reference_marche']} : {row['objet']} | Statut: {row['statut_global']} | "
                f"Titulaire: {row['titulaire']} | Montant: {row['montant_contractuel_ttc']} DT | "
                f"Délai: {row['delai_execution_jours']}j | Suivi: {row['progression_texte_source']}{lots_txt}"
            )

        return f"KPI GLOBAUX : {kpi_globaux}\nDOSSIERS PERTINENTS :\n" + "\n".join(details)

    @staticmethod
    def analyser_fichier_projet(fichier) -> str:
        """Lit un rapport financier (Excel, CSV, PDF) et calcule les KPI exacts."""
        nom = fichier.name.lower()
        if nom.endswith(".pdf"):
            reader = PdfReader(fichier)
            texte = "\n".join([p.extract_text() or "" for p in reader.pages[:10]])
            return f"CONTENU RAPPORT PDF ({fichier.name}) :\n{texte[:6000]}"

        elif nom.endswith((".xlsx", ".xls", ".csv")):
            df = pd.read_csv(fichier) if nom.endswith(".csv") else pd.read_excel(fichier)
            # Calculs automatiques sur les colonnes numériques
            resume_stats = df.describe().to_string()
            return (
                f"DONNÉES FINANCIÈRES IMPORTÉES ({fichier.name} - {len(df)} lignes) :\n"
                f"Colonnes : {list(df.columns)}\n"
                f"Statistiques calculées (Sommes/Moyennes/Min/Max) :\n{resume_stats}\n"
                f"Aperçu des données :\n{df.head(15).to_string(index=False)}"
            )
        return "Format non supporté."