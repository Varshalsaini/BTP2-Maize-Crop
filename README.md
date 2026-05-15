# Maize Crop App (BTP Project)

## Project Structure
- `server/`: Python FastAPI backend for user management and matrix averaging.
- `app/`: Flutter Android application for image collection and data syncing.

## Prerequisites
- Python 3.9+ installed.
- Flutter SDK installed.
- Android Emulator or Physical Device.

## Running the Server
1. Navigate to the `server` directory:
   ```bash
   cd server
   ```
2. Create and activate virtual environment (if not already acting):
   ```bash
   python -m venv venv
   .\venv\Scripts\activate
   ```
3. Run the server using `uvicorn`:
   ```bash
   uvicorn main:app --host 0.0.0.0 --port 8000
   ```
   **Note**: The server is listening on `0.0.0.0`. If you are using the Android Emulator, the app connects to `10.0.2.2:8000` by default. If using a physical device, ensure both computer and phone are on the same Wi-Fi, find your computer's IP (e.g., 192.168.1.X), and update `lib/globals.dart` line 4.

## Running the App
1. Navigate to the `app` directory:
   ```bash
   cd app
   ```
2. Get dependencies:
   ```bash
   flutter pub get
   ```
3. Run the app:
   ```bash
   flutter run
   ```

## 🏗️ Project Architecture & Workflow

This project is a full-stack IoT and Machine Learning solution designed for Maize Crop analysis. It consists of two main parts:

### 1. **Frontend: Flutter Mobile App (`/app`)**
The mobile app acts as the data collection terminal for farmers.
- **`lib/main.dart`**: Entry point and theme configuration.
- **`lib/screens/capture_screen.dart`**: **The Core Engine.** 
  - Handles Camera integration.
  - **Manual Labeling**: Allows users to draw and resize bounding boxes (with +Size/-Size buttons) to mark diseased areas.
  - **Auto-Detection**: Integrated with Roboflow API to automatically detect boxes using a YOLO model.
  - **GPS Tagging**: Automatically captures Latitude/Longitude for every photo to enable "Field Mapping".
  - **Undo/Redo System**: Tracks all box manipulations in a history stack.
- **`lib/screens/sync_screen.dart`**: Handles the communication with the server. It converts high-res images into 64x64 grayscale matrices for analysis and uploads them alongside image metadata.

### 2. **Backend: FastAPI Server (`/server`)**
A Python-based REST API that stores data and performs global analysis.
- **`main.py`**: Contains the API endpoints (`/upload_image`, `/auto_detect`, `/send_data`). It manages file storage and handles communication with the Roboflow ML model.
- **`models.py`**: Defines the SQLite database structure using SQLAlchemy.
  - `User`: Manages login credentials.
  - `ImageRecord`: Stores the file path, user captions, bounding box coordinates, and **GPS location data**.
- **`database.py`**: Configures the SQLite connection for persistence.

---

## 🔄 The Data Workflow

1.  **Capture Phase:** Farmer takes a photo of a maize leaf. The app immediately grabs the phone's **GPS coordinates**.
2.  **Labeling Phase:** The farmer manually draws boxes or clicks **"Auto Detect"** to use AI (Roboflow) to find diseased spots.
3.  **Local Storage:** Data is saved locally in a JSON file (`col_data.json`) so the farmer can work offline in the field.
4.  **Sync Phase:** When back on Wi-Fi/Data, the farmer clicks **"Send"**. The app uploads the Original Image, the Labels (Bounding Boxes), and the GPS location to the server.
5.  **Global Analysis:** The server stores everything. On the **Sync Screen**, the farmer can "Receive" data to see a global Heatmap and see other farmers' findings with 📍 Location stamps.

---

## 🛠️ Key Technologies
- **Flutter & Dart**: Cross-platform mobile UI.
- **FastAPI & Python**: High-performance backend.
- **SQLite**: Local and server-side relational storage.
- **Roboflow (YOLO)**: Computer Vision model for detection.
- **Geolocator**: Spatial data acquisition.
