#!/usr/bin/env python3
"""
Import du tableau de suivi des appels d'offres AFI 2026 (as_.xlsx) vers la base afi_marches_ia v2.

Usage :  python import_suivi_marches_2026.py as_.xlsx afi_marches_ia_seed_suivi_2026.sql
Genere un fichier SQL (INSERT) a executer APRES afi_marches_ia_v2.sql.

Regles :
 - rien n'est invente : une cellule vide ou incoherente donne NULL ;
 - la categorie (travaux, etudes...) est DEDUITE de l'objet -> categorie_deduite = 1, a confirmer ;
 - les delais derives du tableau (J60/J90/J120, +15 jours...) ne sont pas importes : le moteur les recalcule.
"""
import re
import sys
from datetime import date, datetime, timedelta
from openpyxl import load_workbook

SRC = sys.argv[1] if len(sys.argv) > 1 else "as_.xlsx"
OUT = sys.argv[2] if len(sys.argv) > 2 else "afi_marches_ia_seed_suivi_2026.sql"

# Colonnes (1-indexees) du tableau de suivi
C = dict(num=2, ref=3, objet=4, nature=6, delai=7, prog1=8, prog2=9, prog3=10, titul=11,
         plan=12, tuneps=14, ouverture=15, envoi_eval=17, rapport=19, dg=21,
         soumission_cm=28, obs_cm=29, societe=30, num_ca=31, date_ca=32, obs_ca=33,
         sign_pdg=34, recette=35, montant=36)


def sql(v):
    if v is None or v == "":
        return "NULL"
    if isinstance(v, bool):
        return "1" if v else "0"
    if isinstance(v, (int, float)):
        return str(v)
    return "'" + str(v).replace("\\", "\\\\").replace("'", "''") + "'"


def parse_dt(v):
    """-> (date, time|None) ou (None, None). Accepte datetime, serie Excel, 'dd/mm/yyyy [hh:mm]'."""
    if v is None or v == "":
        return None, None
    if isinstance(v, datetime):
        t = v.time() if (v.hour or v.minute) else None
        return v.date(), t
    if isinstance(v, date):
        return v, None
    if isinstance(v, (int, float)):
        if 40000 < v < 60000:
            d = datetime(1899, 12, 30) + timedelta(days=float(v))
            return d.date(), (d.time() if (d.hour or d.minute) else None)
        return None, None
    m = re.search(r"(\d{1,2})/(\d{1,2})/(\d{4})(?:\s+(\d{1,2}):(\d{2}))?", str(v))
    if m:
        d = date(int(m.group(3)), int(m.group(2)), int(m.group(1)))
        t = datetime(2000, 1, 1, int(m.group(4)), int(m.group(5))).time() if m.group(4) else None
        return d, t
    return None, None


def parse_montant(v):
    if v is None:
        return None
    s = str(v).strip().replace(" ", "").replace("\u00a0", "")
    if not re.fullmatch(r"\d+(,\d+)?(\.\d+)?", s):
        return None
    return float(s.replace(",", "."))


def deduire_categorie(objet):
    """Deduction par mots-cles de l'objet (arabe). Toujours marquee 'deduite'."""
    o = objet or ""
    if "مهمة إدارة" in o:          # mission de coordination/controle : testee AVANT "travaux"
        return "ETUDES_AUTRES", "MISSION_CONTROLE"
    if "أشغال" in o or "تهيئة المقر" in o:
        return "TRAVAUX", "TRAVAUX"
    if "دراسة" in o:
        return "ETUDES_AUTRES", "ETUDES"
    if any(k in o for k in ("منظومات", "الإعلامية", "المعلوماتية")):
        return "ETUDES_FOURNITURES_TIC", "FOURNITURES"
    if any(k in o for k in ("تأمين", "دورات تكوينية")):
        return "FOURNITURES_AUTRES", "SERVICES"
    return "FOURNITURES_AUTRES", "FOURNITURES"


def procedure(nature):
    n = (nature or "").strip()
    if "المبسطة" in n:
        return "SIMPLIFIEE", "Procédure simplifiée"
    if "إطارية" in n:
        return "CADRE", "Marché-cadre"
    if "عادية" in n:
        return "ORDINAIRE", "Appel d'offres ordinaire"
    return None, None


def statut_global(txt):
    t = txt or ""
    if "غير مثمر" in t:
        return "INFRUCTUEUX"
    if "بصدد النشر" in t:
        return "PUBLICITE"
    if "لم يرد" in t:
        return "PREPARATION"
    if "بصدد التقييم" in t:
        return "EVALUATION"
    if "في انتظار ابرام العقد" in t:
        return "APPROBATION_SIGNATURE"
    return "PREPARATION"


def titulaire(txt):
    m = re.search(r"صاحب الصفقة:\s*(.*?)\s*في انتظار", txt or "")
    t = m.group(1).strip() if m else None
    return t or None


wb = load_workbook(SRC, data_only=True)
ws = wb.worksheets[0]
rows = []
for r in range(8, ws.max_row + 1):
    g = lambda k: ws.cell(row=r, column=C[k]).value
    if g("ref") is None and g("num") is None and g("objet") is None:
        if all(ws.cell(row=r, column=c).value is None for c in range(2, 12)):
            if r > 60:
                break
            continue
    rows.append((r, {k: g(k) for k in C}))

marches, tranches, jalons = [], [], []
courant = None
for r, d in rows:
    ref = str(d["ref"] or "").strip()
    num = d["num"]
    # fin du tableau (lignes de synthese)
    if num is None and not ref and not d["objet"]:
        continue
    est_tranche = "القسط" in ref
    m_ref = re.search(r"\d{1,2}/\d{4}", ref)
    base_ref = m_ref.group(0) if m_ref else None
    lib = None
    if est_tranche:
        mt = re.search(r"القسط\s+(\S+)", ref)
        lib = ("القسط " + mt.group(1)) if mt else "القسط"
    nouveau = isinstance(num, (int, float)) or (num is not None and str(num).strip().isdigit())

    if nouveau:
        cat, nat = deduire_categorie(d["objet"])
        pcode, plib = procedure(d["nature"])
        prog = " | ".join(str(d[k]).strip() for k in ("prog1", "prog2", "prog3") if d[k])
        statut_src = str(d["titul"] or "")
        reference = base_ref if base_ref else "PLAN2026-%02d" % int(num)
        provisoire = 0 if base_ref else 1
        if "غير مبرمج" in str(d["plan"] or ""):
            inscrit = 0
        else:
            inscrit = 1
        courant = dict(
            numero=int(num), reference=reference, provisoire=provisoire, objet=str(d["objet"] or ""),
            cat=cat, nat=nat, pcode=pcode, plib=plib, inscrit=inscrit,
            dg=(1 if str(d["dg"]).strip() == "Oui" else 0 if str(d["dg"]).strip() == "Non" else None),
            delai=int(d["delai"]) if isinstance(d["delai"], (int, float)) else None,
            titulaire=titulaire(statut_src), prog=prog, statut=statut_global(prog + " " + statut_src),
            montant=parse_montant(d["montant"]), tr_montants=[],
        )
        marches.append(courant)
        # jalons (une ligne par evenement date)
        def add(code, v, piece=None, obs=None):
            dt, tm = parse_dt(v)
            if dt:
                jalons.append((reference, code, dt, tm, piece, obs))
        add("PLAN_INSERTION", d["plan"])
        add("PUBLICATION_TUNEPS", d["tuneps"])
        add("DATE_OUVERTURE_OFFRES", d["ouverture"])
        add("RECEPTION_DOSSIER_EVALUATION", d["envoi_eval"], None, "Date d'envoi pour évaluation (tableau de suivi)")
        add("RECEPTION_RAPPORT_EVALUATION", d["rapport"])
        add("SOUMISSION_COMMISSION_CONTROLE", d["soumission_cm"], None,
            (str(d["obs_cm"]) if d["obs_cm"] else None))
        piece_ca = ("CA n° %s" % str(d["num_ca"]).strip()) if d["num_ca"] else None
        add("DECISION_CONSEIL_ADMINISTRATION", d["date_ca"], piece_ca,
            (str(d["obs_ca"]) if d["obs_ca"] else None))
        add("SIGNATURE_PDG", d["sign_pdg"])
        add("ENREGISTREMENT_RECETTE_FINANCES", d["recette"])
        if est_tranche:
            tr_t = titulaire(statut_src)
            infruct = "غير مثمر" in statut_src
            tranches.append((reference, lib, tr_t, parse_montant(d["montant"]),
                             "INFRUCTUEUSE" if infruct else ("ATTRIBUEE" if tr_t else "EN_ATTENTE")))
    elif est_tranche and courant is not None:
        statut_src = str(d["titul"] or "")
        tr_t = titulaire(statut_src)
        infruct = "غير مثمر" in statut_src
        tranches.append((courant["reference"], lib, tr_t, parse_montant(d["montant"]),
                         "INFRUCTUEUSE" if infruct else ("ATTRIBUEE" if tr_t else "EN_ATTENTE")))

# montant contractuel d'un marche a tranches = somme des tranches attribuees
for m in marches:
    trs = [t for t in tranches if t[0] == m["reference"] and t[3] is not None]
    if trs:
        m["montant"] = round(sum(t[3] for t in trs), 3)
    if m["statut"] == "INFRUCTUEUX":
        m["montant"] = None

out = ["-- Genere par import_suivi_marches_2026.py a partir de as_.xlsx (tableau de suivi AFI 2026)",
       "-- A executer apres afi_marches_ia_v2.sql",
       "USE `afi_marches_ia`;", "SET NAMES utf8mb4;", ""]
cols = ("numero_ordre,reference_marche,reference_provisoire,objet,objet_langue,categorie_commande,nature_prestation,"
        "categorie_deduite,procedure_code,procedure_retenue,inscrit_plan_annuel,autorisation_dg_requise,titulaire,"
        "montant_contractuel_ttc,delai_execution_jours,statut_global,progression_texte_source,source_donnee")
out.append("INSERT INTO `marches` (%s) VALUES" % cols)
vals = []
for m in marches:
    vals.append("(%s,%s,%s,%s,'ar',%s,%s,1,%s,%s,%s,%s,%s,%s,%s,%s,%s,'EXCEL_SUIVI_2026')" % (
        m["numero"], sql(m["reference"]), m["provisoire"], sql(m["objet"]), sql(m["cat"]), sql(m["nat"]),
        sql(m["pcode"]), sql(m["plib"]), m["inscrit"], sql(m["dg"]), sql(m["titulaire"]),
        sql(m["montant"]), sql(m["delai"]), sql(m["statut"]), sql(m["prog"] or None)))
out.append(",\n".join(vals) + ";\n")

if tranches:
    out.append("INSERT INTO `marche_tranches` (`marche_id`,`libelle`,`titulaire`,`montant_ttc`,`statut`) VALUES")
    out.append(",\n".join("((SELECT id FROM marches WHERE reference_marche=%s),%s,%s,%s,%s)" % (
        sql(t[0]), sql(t[1]), sql(t[2]), sql(t[3]), sql(t[4])) for t in tranches) + ";\n")

out.append("INSERT INTO `jalons_et_evenements` (`marche_id`,`type_evenement`,`date_evenement`,`heure_evenement`,"
           "`piece_justificative`,`source_donnee`,`observations`) VALUES")
out.append(",\n".join("((SELECT id FROM marches WHERE reference_marche=%s),%s,%s,%s,%s,'EXCEL_SUIVI_2026',%s)" % (
    sql(j[0]), sql(j[1]), sql(j[2].isoformat()), sql(j[3].strftime("%H:%M:%S") if j[3] else None),
    sql(j[4]), sql(j[5])) for j in jalons) + ";\n")

with open(OUT, "w", encoding="utf-8") as f:
    f.write("\n".join(out))
print("marches=%d tranches=%d jalons=%d -> %s" % (len(marches), len(tranches), len(jalons), OUT))
