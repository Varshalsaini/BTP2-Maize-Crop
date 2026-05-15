from sqlalchemy import create_engine, text
import json

DATABASE_URL = "sqlite:///./maize_gps.db"
engine = create_engine(DATABASE_URL)

def view_data():
    with engine.connect() as conn:
        print("\n--- Users ---")
        result = conn.execute(text("SELECT id, username FROM users"))
        users = result.fetchall()
        for row in users:
            print(f"ID: {row.id}, Username: {row.username}")

        print("\n--- Matrix Data ---")
        result = conn.execute(text("SELECT id, owner_id, matrix_json FROM matrix_data"))
        data = result.fetchall()
        if not data:
            print("No data uploaded yet.")
        for row in data:
            try:
                matrix = json.loads(row.matrix_json)
                print(f"Data ID: {row.id}, Owner ID: {row.owner_id}, Matrix Shape: ({len(matrix)}, {len(matrix[0])})")
            except:
                 print(f"Data ID: {row.id}, Owner ID: {row.owner_id} (Invalid JSON)")

if __name__ == "__main__":
    view_data()
