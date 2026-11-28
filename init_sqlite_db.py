import os
import re
import sqlite3

DB_FILE = "afi_marches.db"
SQL_FILES = ["afi_marches_ia_v2.sql", "afi_marches_ia_seed_suivi_2026.sql"]


def convert_mysql_to_sqlite(sql_text):
    # SQLite ne connait pas CREATE OR REPLACE VIEW
    sql_text = re.sub(r"CREATE\s+OR\s+REPLACE\s+VIEW\s+(`?\w+`?)",
                      r"DROP VIEW IF EXISTS \1;\nCREATE VIEW \1", sql_text, flags=re.IGNORECASE)
    # Supprime les commandes spécifiques MariaDB/MySQL
    sql_text = re.sub(r"CREATE DATABASE.*?;", "", sql_text, flags=re.IGNORECASE | re.DOTALL)
    sql_text = re.sub(r"USE\s+`?afi_marches_ia`?\s*;", "", sql_text, flags=re.IGNORECASE)
    sql_text = re.sub(r"SET\s+NAMES.*?;", "", sql_text, flags=re.IGNORECASE)
    sql_text = re.sub(r"SET\s+FOREIGN_KEY_CHECKS.*?;", "", sql_text, flags=re.IGNORECASE)
    sql_text = re.sub(r"ENGINE\s*=\s*InnoDB", "", sql_text, flags=re.IGNORECASE)
    sql_text = re.sub(r"COMMENT\s+'(?:''|[^'])*'", "", sql_text, flags=re.IGNORECASE)
    sql_text = re.sub(r"ON UPDATE CURRENT_TIMESTAMP", "", sql_text, flags=re.IGNORECASE)
    
    # Adapte les types de données
    sql_text = re.sub(r"\bINT\s+AUTO_INCREMENT\s+PRIMARY\s+KEY\b", "INTEGER PRIMARY KEY AUTOINCREMENT", sql_text, flags=re.IGNORECASE)
    sql_text = re.sub(r"\bBIGINT\s+AUTO_INCREMENT\s+PRIMARY\s+KEY\b", "INTEGER PRIMARY KEY AUTOINCREMENT", sql_text, flags=re.IGNORECASE)
    sql_text = re.sub(r"\bENUM\s*\([^)]+\)", "TEXT", sql_text, flags=re.IGNORECASE)
    sql_text = re.sub(r"\b(?:TINYINT|SMALLINT|MEDIUMTEXT|JSON|YEAR)\b", "TEXT", sql_text, flags=re.IGNORECASE)
    sql_text = re.sub(r"\bDECIMAL\s*\(\d+,\s*\d+\)", "REAL", sql_text, flags=re.IGNORECASE)
    sql_text = re.sub(r"\bCHAR\s*\(\d+\)", "TEXT", sql_text, flags=re.IGNORECASE)
    
    # Nettoie les index FULLTEXT / KEY spécifiques MySQL et les préfixes d'index comme url(300)
    sql_text = re.sub(r",\s*(?:FULLTEXT\s+)?KEY\s+`[^`]+`\s*\([^)]+\)", "", sql_text, flags=re.IGNORECASE)
    sql_text = re.sub(r"UNIQUE KEY\s+`[^`]+`", "UNIQUE", sql_text, flags=re.IGNORECASE)
    sql_text = re.sub(r"`url`\(\d+\)", "`url`", sql_text, flags=re.IGNORECASE)
    
    # Échappement des apostrophes style MySQL (\') -> SQLite ('')
    sql_text = sql_text.replace("\\'", "''")
    return sql_text


def build_sqlite():
    # Supprime l'ancien fichier incomplet s'il existe
    if os.path.exists(DB_FILE):
        os.remove(DB_FILE)

    conn = sqlite3.connect(DB_FILE)
    cursor = conn.cursor()
    
    for filename in SQL_FILES:
        print(f"Importation de {filename}...")
        with open(filename, "r", encoding="utf-8") as f:
            raw_sql = f.read()
        clean_sql = convert_mysql_to_sqlite(raw_sql)
        cursor.executescript(clean_sql)
        
    conn.commit()
    
    # Vérification
    cursor.execute("SELECT COUNT(*) FROM marches")
    nb_marches = cursor.fetchone()[0]
    cursor.execute("SELECT COUNT(*) FROM articles_juridiques")
    nb_articles = cursor.fetchone()[0]
    print(f"Succès ! Base '{DB_FILE}' créée avec {nb_marches} marchés AFI et {nb_articles} articles juridiques.")
    conn.close()


if __name__ == "__main__":
    build_sqlite()