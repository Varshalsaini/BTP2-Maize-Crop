from fastapi import FastAPI, Depends, HTTPException, File, UploadFile, Form
from fastapi.responses import JSONResponse, FileResponse
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel
from sqlalchemy.orm import Session
from passlib.context import CryptContext
from inference_sdk import InferenceHTTPClient
import os
import uuid
import json
import zipfile
import shutil
import numpy as np
import tempfile
from google import genai
from datetime import datetime
from typing import List, Optional
from dotenv import load_dotenv

# Load environment variables
load_dotenv()

# Configure Gemini Client (New SDK)
GEMINI_API_KEY = os.getenv("GEMINI_API_KEY")
client_gemini = genai.Client(api_key=GEMINI_API_KEY)

ROBOFLOW_CLIENT = InferenceHTTPClient(
    api_url="https://serverless.roboflow.com",
    api_key=os.getenv("ROBOFLOW_API_KEY")
)

import models, database

# Database Setup
models.Base.metadata.create_all(bind=database.engine)

# Create uploads directory
UPLOAD_DIR = os.path.join(os.path.dirname(__file__), "uploads")
os.makedirs(UPLOAD_DIR, exist_ok=True)

def get_db():
    db = database.SessionLocal()
    try:
        yield db
    finally:
        db.close()

# Password Hashing
pwd_context = CryptContext(schemes=["bcrypt"], deprecated="auto")

app = FastAPI()

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Serve uploaded images as static files
app.mount("/uploads", StaticFiles(directory=UPLOAD_DIR), name="uploads")

class UserAuth(BaseModel):
    username: str
    password: str

class MatrixData(BaseModel):
    username: str
    matrix: List[List[float]] 

# ---- Auth Endpoints ----

@app.post("/register")
def register(user: UserAuth, db: Session = Depends(get_db)):
    db_user = db.query(models.User).filter(models.User.username == user.username).first()
    if db_user:
        raise HTTPException(status_code=400, detail="User already exists")
    
    hashed_password = pwd_context.hash(user.password)
    new_user = models.User(username=user.username, hashed_password=hashed_password)
    db.add(new_user)
    db.commit()
    db.refresh(new_user)
    return {"message": "User registered successfully"}

@app.post("/login")
def login(user: UserAuth, db: Session = Depends(get_db)):
    db_user = db.query(models.User).filter(models.User.username == user.username).first()
    if not db_user or not pwd_context.verify(user.password, db_user.hashed_password):
        raise HTTPException(status_code=401, detail="Invalid credentials")
    return {"message": "Login successful"}

# ---- Matrix Endpoints (existing) ----

@app.post("/send_data")
def send_data(data: MatrixData, db: Session = Depends(get_db)):
    db_user = db.query(models.User).filter(models.User.username == data.username).first()
    if not db_user:
         raise HTTPException(status_code=401, detail="User not found")
    
    matrix = np.array(data.matrix)
    if matrix.ndim != 2:
         raise HTTPException(status_code=400, detail="Data must be a 2D matrix")

    matrix_json = json.dumps(data.matrix)
    new_data = models.MatrixData(owner_id=db_user.id, matrix_json=matrix_json)
    db.add(new_data)
    db.commit()
    
    return {"message": "Data received and stored"}

@app.get("/receive_data")
def receive_data(algorithm: str = "fedavg", db: Session = Depends(get_db)):
    all_data = db.query(models.MatrixData).all()
    if not all_data:
        return {"status": "no_data", "matrix": []}
    
    clean_matrices = []
    for d in all_data:
        try:
             mat = json.loads(d.matrix_json)
             clean_matrices.append(mat)
        except:
             continue

    if not clean_matrices:
         return {"status": "no_data", "matrix": []}

    try:
        stacked = np.array(clean_matrices)
        if stacked.ndim != 3:
             return {"status": "error", "message": "Inconsistent matrix dimensions"}

        if algorithm == "fedavg":
            # Simple Federated Averaging
            result = np.mean(stacked, axis=0)
        
        elif algorithm == "fedprox":
            # Federated Proximal (Simulated with a smaller learning rate/proximal regularization)
            # In a real scenario, this would involve a mu parameter
            mu = 0.01
            global_model = np.mean(stacked, axis=0) # Placeholder for actual global model
            result = global_model - mu * (global_model - np.mean(stacked, axis=0))

        elif algorithm == "fedadam":
            # Federated Adam (Server-side adaptive optimization)
            # Simplified version for demonstration
            beta1 = 0.9
            beta2 = 0.999
            eps = 1e-8
            m = np.zeros_like(stacked[0])
            v = np.zeros_like(stacked[0])
            
            avg_grad = np.mean(stacked, axis=0)
            m = beta1 * m + (1 - beta1) * avg_grad
            v = beta2 * v + (1 - beta2) * (avg_grad ** 2)
            result = m / (np.sqrt(v) + eps)

        else:
            result = np.mean(stacked, axis=0)

        return {"status": "success", "algorithm": algorithm, "matrix": result.tolist()}
    except Exception as e:
        return {"status": "error", "message": str(e)}

# ---- Image Upload Endpoints (NEW) ----

@app.post("/upload_image")
async def upload_image(
    image: UploadFile = File(...),
    username: str = Form(...),
    caption: str = Form(""),
    description: str = Form(""),
    bboxes: str = Form("[]"),  # JSON string of bboxes
    latitude: float = Form(0.0),
    longitude: float = Form(0.0),
    db: Session = Depends(get_db)
):
    db_user = db.query(models.User).filter(models.User.username == username).first()
    if not db_user:
        raise HTTPException(status_code=401, detail="User not found")
    
    # Save image to uploads/
    ext = os.path.splitext(image.filename)[1] if image.filename else ".jpg"
    unique_name = f"{uuid.uuid4().hex}{ext}"
    file_path = os.path.join(UPLOAD_DIR, unique_name)
    
    with open(file_path, "wb") as f:
        content = await image.read()
        f.write(content)
    
    # Save record in DB
    new_record = models.ImageRecord(
        filename=unique_name,
        caption=caption,
        description=description,
        bboxes_json=bboxes,
        latitude=latitude,
        longitude=longitude,
        owner_id=db_user.id,
    )
    db.add(new_record)
    db.commit()
    
    return {"message": "Image uploaded", "filename": unique_name}

@app.get("/get_images")
def get_images(db: Session = Depends(get_db)):
    all_images = db.query(models.ImageRecord).all()
    if not all_images:
        return {"status": "no_data", "images": []}
    
    result = []
    for img in all_images:
        result.append({
            "id": img.id,
            "filename": img.filename,
            "caption": img.caption,
            "description": img.description,
            "bboxes": json.loads(img.bboxes_json),
            "username": img.owner.username if img.owner else "unknown",
            "latitude": img.latitude,
            "longitude": img.longitude
        })
    return {"status": "success", "images": result}

@app.get("/export_dataset")
def export_dataset(db: Session = Depends(get_db)):
    all_images = db.query(models.ImageRecord).all()
    
    dataset = {
        "export_date": datetime.now().isoformat(),
        "total_images": len(all_images),
        "data": []
    }
    
    for img in all_images:
        dataset["data"].append({
            "image_id": img.id,
            "file_name": img.filename,
            "uploader": img.owner.username if img.owner else "unknown",
            "annotations": json.loads(img.bboxes_json),
            "location": {
                "latitude": img.latitude,
                "longitude": img.longitude
            },
            "metadata": {
                "caption": img.caption,
                "description": img.description
            }
        })
    
    # Save to a temporary file
    temp_file = "maize_dataset.json"
    with open(temp_file, "w") as f:
        json.dump(dataset, f, indent=4)
        
    return FileResponse(
        path=temp_file,
        filename="maize_dataset.json",
        media_type="application/json"
    )

@app.get("/export_zip")
def export_zip(db: Session = Depends(get_db)):
    all_images = db.query(models.ImageRecord).all()
    
    # 1. Prepare JSON annotations
    dataset = {
        "export_date": datetime.now().isoformat(),
        "total_images": len(all_images),
        "data": []
    }
    for img in all_images:
        dataset["data"].append({
            "image_id": img.id,
            "file_name": img.filename,
            "uploader": img.owner.username if img.owner else "unknown",
            "annotations": json.loads(img.bboxes_json),
            "location": {"lat": img.latitude, "lng": img.longitude},
            "metadata": {"caption": img.caption, "description": img.description}
        })
    
    json_filename = "dataset.json"
    with open(json_filename, "w") as f:
        json.dump(dataset, f, indent=4)
        
    # 2. Bundle into ZIP
    zip_filename = "maize_full_dataset.zip"
    with zipfile.ZipFile(zip_filename, 'w') as zipf:
        # Add JSON
        zipf.write(json_filename)
        # Add all images from uploads folder
        for filename in os.listdir(UPLOAD_DIR):
            file_path = os.path.join(UPLOAD_DIR, filename)
            if os.path.isfile(file_path):
                zipf.write(file_path, arcname=f"images/{filename}")
                
    return FileResponse(
        path=zip_filename,
        filename="maize_full_dataset.zip",
        media_type="application/zip"
    )

# ---- Auto Detect ML Endpoints (NEW) ----

@app.post("/auto_detect")
async def auto_detect(
    image: UploadFile = File(...)
):
    ext = os.path.splitext(image.filename)[1] if image.filename else ".jpg"
    temp_name = f"{uuid.uuid4().hex}{ext}"
    temp_path = os.path.join(tempfile.gettempdir(), temp_name)
    
    with open(temp_path, "wb") as f:
        content = await image.read()
        f.write(content)
        
    try:
        result = ROBOFLOW_CLIENT.infer(temp_path, model_id="btp-2-o2cgi/1")
        predictions = result.get("predictions", [])
        image_info = result.get("image", {})
        
        # --- AI Label Refinement ---
        # If the model is just returning 'disease', we can use the AI Agent to refine it.
        # This makes the boxes in Flutter much smarter!
        for pred in predictions:
            if pred.get("class", "").lower() == "disease":
                try:
                    # Quick prompt for the AI to identify the specific disease in the box
                    # We pass the whole image but tell it the detection exists
                    refine_prompt = f"Identify the specific maize disease (Northern Leaf Blight, Gray Leaf Spot, or Common Rust) based on the image. Answer with ONLY the name."
                    refine_response = client_gemini.models.generate_content(
                        model='gemini-1.5-flash',
                        contents=[refine_prompt, types.Part.from_bytes(data=content, mime_type='image/jpeg')]
                    )
                    refined_name = refine_response.text.strip()
                    if refined_name and len(refined_name) < 30:
                        pred["class"] = refined_name
                except:
                    pass # Fallback to generic if AI fails
        
        # We forward the raw raw Roboflow objects (with x, y, width, height) down to Flutter.
        return {
            "status": "success", 
            "predictions": predictions, 
            "width": image_info.get("width"), 
            "height": image_info.get("height")
        }
    except Exception as e:
        return {"status": "error", "message": str(e)}
    finally:
        if os.path.exists(temp_path):
            os.remove(temp_path)

@app.post("/recommend_treatment")
async def recommend_treatment(
    image: UploadFile = File(...),
    detection_label: str = Form("disease")
):
    # Save temp image for Gemini analysis
    ext = os.path.splitext(image.filename)[1] if image.filename else ".jpg"
    temp_name = f"agent_{uuid.uuid4().hex}{ext}"
    temp_path = os.path.join(tempfile.gettempdir(), temp_name)
    
    content = await image.read()
    with open(temp_path, "wb") as f:
        f.write(content)
        
    try:
        prompt = f"""
        Act as an expert agricultural AI agent. 
        A vision model has detected '{detection_label}' in this maize crop image.
        
        1. Identify the specific disease if possible (e.g., Common Rust, Gray Leaf Spot, Northern Leaf Blight).
        2. Provide detailed organic and chemical treatment recommendations.
        3. Provide general precautions and preventive measures for the future.
        4. If the leaf looks healthy despite the detection, provide general maize care tips.
        
        Format the response in Markdown with clear headings.
        """
        
        try:
            # Prepare parts for the new SDK
            from google.genai import types
            
            response = client_gemini.models.generate_content(
                model='gemini-1.5-flash',
                contents=[
                    prompt,
                    types.Part.from_bytes(data=content, mime_type='image/jpeg')
                ]
            )
            
            return {
                "status": "success",
                "recommendation": response.text
            }
        except Exception as e:
            print(f"Gemini API Error: {e}. Falling back to local knowledge base.")
            
            # Expanded Expert Fallback Knowledge Base
            kb = {
                "rust": """### 🌽 Expert Advice: Common Rust
**Identification:** Small, cinnamon-brown pustules (spots) on both leaf surfaces.
**Organic Treatment:** 
- Apply Neem oil or sulfur-based sprays.
- Remove and burn heavily infected lower leaves.
**Chemical Treatment:** 
- Use fungicides containing Mancozeb or Azoxystrobin (e.g., Amistar).
**⚠️ Precautions:** 
- Plant rust-resistant maize hybrids.
- Avoid excessive nitrogen fertilization.
- Ensure proper plant spacing for air circulation.""",
                
                "spot": """### 🌽 Expert Advice: Gray Leaf Spot
**Identification:** Long, narrow, rectangular gray-to-tan lesions running parallel to leaf veins.
**Organic Treatment:** 
- 2-year crop rotation with non-host crops like soybeans or groundnuts.
- Deep plowing to bury infected crop residue.
**Chemical Treatment:** 
- Apply fungicides like Pyraclostrobin early in the infection cycle.
**⚠️ Precautions:** 
- Avoid overhead irrigation in the evening.
- Clear all weed hosts from the field borders.
- Use balanced NPK fertilization to strengthen cell walls.""",
                
                "blight": """### 🌽 Expert Advice: Northern Leaf Blight
**Identification:** Large, cigar-shaped, grayish-green to tan lesions (up to 6 inches long).
**Organic Treatment:** 
- Use compost tea or biological agents like Bacillus subtilis.
- Clean all farm equipment after working in infected fields.
**Chemical Treatment:** 
- Fungicides containing Propiconazole or Tebuconazole are highly effective.
**⚠️ Precautions:** 
- Till the soil deeply after harvest to speed up residue decomposition.
- Monitor fields weekly during high humidity/warm weather.
- Avoid late planting.""",

                "unknown": """### 🔍 Expert Advice: Unknown Condition
**Observation:** The symptoms do not perfectly match Common Rust or Blights.
**Advice:**
- Monitor the spot for 3-5 days. If it spreads rapidly, consult a local agricultural officer.
- Ensure the plant is not suffering from Nitrogen deficiency (yellowing) or Heat stress.
**⚠️ Precautions:** 
- Keep the field free of stagnant water.
- Sanitize your hands and tools before moving to healthy plants.""",

                "healthy": """### ✨ Your Maize is Healthy!
**Care Tips:**
- **Watering:** Keep soil moist during the flowering stage.
- **Nutrition:** Apply top-dress Urea if the plant looks pale green.
- **Scouting:** Check under the leaves for any hidden pests.
**Great job! Your crop looks strong.**"""
            }
            
            # Smart matching logic for specific disease names
            lbl = detection_label.lower()
            if "rust" in lbl: 
                advice = kb["rust"]
            elif "spot" in lbl or "gray" in lbl or "grey" in lbl: 
                advice = kb["spot"]
            elif "blight" in lbl or "northern" in lbl: 
                advice = kb["blight"]
            elif "unknown" in lbl:
                advice = kb["unknown"]
            elif "disease" in lbl or "infected" in lbl: 
                # Smart default: If it's a general disease label, try to guess from common symptoms
                advice = "### 🌽 Potential Disease Detected\n" + kb["rust"]
            else: 
                advice = kb["healthy"]
            
            return {
                "status": "success",
                "recommendation": advice + "\n\n*(Note: This is an offline expert recommendation as the AI service is currently unavailable.)*"
            }
    finally:
        if os.path.exists(temp_path):
            os.remove(temp_path)

# ---- Clear Endpoints ----

@app.post("/clear_data")
def clear_data(db: Session = Depends(get_db)):
    try:
        db.query(models.MatrixData).delete()
        db.query(models.ImageRecord).delete()
        db.commit()
        # Also clear uploaded files
        for f in os.listdir(UPLOAD_DIR):
            os.remove(os.path.join(UPLOAD_DIR, f))
        return {"message": "All data cleared"}
    except Exception as e:
         raise HTTPException(status_code=500, detail=str(e))

if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=8000)
