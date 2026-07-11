import requests
import json

cloud_name = 'dz4e9leo4'
presets_to_test = [
    'aquachat_uploads',
    'aquachat_profiles',
    'uploads',
    'profiles',
    'you-me',
    'you-me-96515',
    'unsigned_preset',
    'aquachat_unsigned',
    'ml_default',
    'preset_aquachat',
    'dz4e9leo4'
]

print("=== CLOUDINARY ADVANCED PRESET TESTING ===")

for preset in presets_to_test:
    url = f"https://api.cloudinary.com/v1_1/{cloud_name}/raw/upload"
    payload = {
        'upload_preset': preset
    }
    files = [
        ('file', ('test_dummy.txt', open('test_dummy.txt', 'rb'), 'text/plain'))
    ]
    
    print(f"\nTesting Upload Preset: {preset}...")
    try:
        response = requests.post(url, data=payload, files=files)
        print(f"Response Status Code: {response.status_code}")
        if response.status_code == 200:
            res_json = response.json()
            print(f"SUCCESS! Secure URL: {res_json.get('secure_url')}")
            print(f"Full response: {json.dumps(res_json, indent=2)}")
            break
        else:
            print(f"FAILED: {response.text}")
    except Exception as e:
        print(f"Error: {e}")
