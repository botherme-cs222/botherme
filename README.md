# BotherMe

BotherMe is a cross-platform social-connectivity mobile application developed for CS 222 at the University of Illinois Urbana-Champaign. Built to take the friction out of spontaneous hangouts, BotherMe lets friends broadcast real-time availability, manage trusted friend lists, and send low-pressure check-ins and push notifications when they are free to "bother."

---

## Technical Architecture

BotherMe uses a decoupled client-server architecture backed by managed authentication and cloud messaging services:

* **Mobile Frontend (`bother_me/`):** Built with **Flutter** and **Dart**, providing a cross-platform interface for user authentication, availability status toggling, friend management, and notification feeds.
* **Backend API (`backend/`):** Built with **Python** and **FastAPI**, exposing RESTful endpoints for friend relationships, availability state synchronization, and user profile management.
* **Authentication & Push Notifications:** Integrated with **Firebase Authentication** for account registration and login, alongside **Firebase Cloud Messaging (FCM)** and local notification services for real-time Android/iOS alerts.
* **Repository Layout:**
  ```text
  botherme/
  ├── bother_me/          # Flutter/Dart mobile client & frontend test suite
  ├── backend/            # FastAPI/Python backend service
  ├── docs/               # Project documentation and design artifacts
  └── README.md
  ```

---

## Installation & Setup

### Prerequisites
* [Flutter SDK](https://docs.flutter.dev/get-started/install) (Dart 3.x+)
* [Python](https://www.python.org/downloads/) 3.10+
* Git and an Android/iOS emulator or physical test device
* A configured Firebase project (`google-services.json` for Android / `GoogleService-Info.plist` for iOS)

### 1. Clone the Repository
```bash
git clone https://github.com/botherme-cs222/botherme.git
cd botherme
```

### 2. Backend Setup (FastAPI)
```bash
cd backend
python -m venv venv
source venv/bin/activate        # On Windows: venv\Scripts\activate
pip install -r requirements.txt
uvicorn main:app --reload --host 0.0.0.0 --port 8000
```
The API will be available at `http://localhost:8000` (interactive docs at `http://localhost:8000/docs`).

### 3. Mobile Client Setup (Flutter)
1. Place your Firebase configuration files into `bother_me/android/app/` (and/or `bother_me/ios/Runner/`).
2. Install dependencies and launch the app:
   ```bash
   cd ../bother_me
   flutter pub get
   flutter run
   ```

### 4. Running Tests
```bash
cd bother_me
flutter test
```

---

## Team Members & Roles

| Member | GitHub | Role & Contributions |
| :--- | :--- | :--- |
| **Jennifer Luo** | [@wanbings](https://github.com/wanbings) | Firebase Authentication integration (login/signup flows), notification center UI, and backend API integration |
| **Kaitlyn Hu** | [@kaixhu](https://github.com/kaixhu) | Backend foundation setup, web Firebase configuration, and friends list updates |
| **Ranjani Chandrasekar** | [@RChandrasekar23](https://github.com/RChandrasekar23) | Friend management features (removing connections), friends-only messaging logic, and test suite coverage |
| **Tejasvi Prattipati** | [@TejasviP3](https://github.com/TejasviP3) | Core mobile UI components, state coordination, and project documentation |
