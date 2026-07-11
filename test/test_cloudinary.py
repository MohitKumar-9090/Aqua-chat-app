import requests
import json

# Cloud name found in production URLs: dz4e9leo4
# We will test uploading a small dummy text as a file

cloud_name = 'dz4e9leo4'
presets_to_test = ['aquachat_preset', 'aquachat', 'default_preset', 'preset']

# Create a small dummy text file to upload
with open('test_dummy.txt', 'w') as f:
    f.write('This is a test file for Cloudinary upload validation in AquaChat.')

print("=== CLOUDINARY UPLOAD PRESET TESTING ===")

for preset in presets_to_test:
    url = f"https://api.cloudinary.com/v1_1/{cloud_name}/raw/upload"
    payload = {
        'upload_preset': preset
    }
    files = [
        ('file', ('test_dummy.txt', open('test_dummy.txt', 'rb'), 'text/plain'))
    ]
    
    print(f"\nTesting Cloud Name: {cloud_name} | Upload Preset: {preset}...")
    try:
        response = requests.post(url, data=payload, files=files)
        print(f"Response Status Code: {response.statusCode if hasattr(response, 'statusCode') else response.status_code}")
        if response.status_code == 200:
            res_json = response.json()
            print(f"SUCCESS! Secure URL: {res_json.get('secure_url')}")
            print(f"Full response: {json.dumps(res_json, indent=2)}")
            # We found the working preset! Let's stop.
            break
        else:
            print(f"FAILED: {response.text}")
    except Exception as e:
        print(f"Error during upload: {e}")
