import firebase_admin
from firebase_admin import credentials
from firebase_admin import firestore
import json

try:
    cred = credentials.Certificate('d:/you-me-96515-firebase-adminsdk-fbsvc-538c851338.json')
except Exception:
    cred = credentials.Certificate('d:/you-me-96515-firebase-adminsdk-fbsvc-04532fca13.json')

firebase_admin.initialize_app(cred)

db = firestore.client()

print("=== FIRESTORE COLLECTIONS AUDIT ===")

# List all collections
collections = db.collections()
for col in collections:
    print(f"\nCollection: {col.id}")
    docs = col.limit(5).get()
    print(f"Found {len(docs)} documents (printing up to 3):")
    for doc in docs[:3]:
        print(f"  Document ID: {doc.id}")
        print(f"  Data: {json.dumps(doc.to_dict(), default=str, indent=2)}")
        
        # If collection is chats, also list messages subcollection
        if col.id == 'chats':
            subcols = doc.reference.collections()
            for subcol in subcols:
                print(f"    Subcollection: {subcol.id}")
                subdocs = subcol.limit(3).get()
                for subdoc in subdocs:
                    print(f"      Message ID: {subdoc.id}")
                    print(f"      Message Data: {json.dumps(subdoc.to_dict(), default=str, indent=2)}")
