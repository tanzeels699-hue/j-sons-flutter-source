# AGENTS.md — J & SONS ENTERPRISES Flutter Application

## Project Overview
Customer Management System for J & SONS ENTERPRISES. Flutter application with SQLite local database, Firebase Firestore synchronization, local image server integration, PDF reporting, and offline synchronization.

---

## Architecture Summary

### Flutter Application Structure
```
lib/
├── main.dart                          # App entry point, UI, image rendering logic
├── database/
│   └── database_helper.dart            # SQLite (sqflite) - orders, vendors, order_number_history, image_upload_queue
├── models/
│   └── order_model.dart                # Order data model with sync metadata
├── services/
│   ├── database_helper.dart            # (Reference to database/database_helper.dart)
│   ├── local_image_server_configuration.dart   # Secure storage for server URL + API key
│   ├── local_image_server_upload_service.dart # Image upload via PUT to local server
│   ├── local_image_server_health_service.dart # Health checks via /health endpoint
│   ├── offline_order_sync_service.dart # Orchestrates order sync + image upload
│   ├── order_cloud_store.dart          # Firestore write operations
│   ├── managed_image_storage.dart      # Local image copy with stable IDs
│   ├── order_history_service.dart      # Audit history logging to Firestore
│   ├── firebase_options.dart           # Firebase configuration
│   └── diagnostic_*.dart               # Diagnostic utilities
├── screens/
│   ├── vendor_report_screen.dart       # Vendor reporting, analytics, PDF generation
│   └── audit_history_screen.dart       # Audit history display
├── utils/
│   ├── constants.dart                  # AppColors, AppSpacing, AppRadii, AppElevation
│   ├── order_date_utils.dart           # Date parsing for SQLite/Firestore
│   ├── stable_id.dart                  # UUID generation for images/orders
│   └── vendor_analytics_helper.dart    # Revenue/order analytics calculations
├── theme/
│   └── app_theme.dart                  # Material theme configuration
└── widgets/
    └── status_indicator.dart           # Connection/status display widgets
```

---

## Core Systems

### SQLite Database (database_helper.dart)
- **Tables**: `orders`, `vendors`, `order_number_history`, `image_upload_queue`
- **Schema version**: 11 (with migration logic in `_onUpgrade`)
- **Key order fields**: `firebaseId` (PK for sync), `vendorName`, `orderNumber`, `imagePath`, `localImageServerId`, `localImageServerExtension`, `syncStatus`, `historySyncStatus`, `syncAttemptCount`, `syncNextAttemptAt`, `syncError`, `delivered`, `deliveredAt`, `deliveryLatitude`, `deliveryLongitude`
- **Image queue fields**: `queueItemId` (PK), `orderId` (firebaseId), `localImagePath`, `uploadStatus` (pending/uploading/uploaded/retryable/failed/reconciliation), `uploadProvider`, `metadataSyncStatus`, `attemptCount`, `nextAttemptAt`, `metadataNextAttemptAt`, `lastError`
- **Vendor code**: Generated from vendor name (prefix + hash)

### Firestore Integration (order_cloud_store.dart, order_history_service.dart)
- **Collections**: `orders` (document ID = firebaseId), `order_history` (document ID = create_{firebaseId})
- **Fields synced**: All order fields + `localImageServerId`, `localImageServerExtension`
- **History action**: `CREATE` with timestamp and order data

### Local Image Server Integration
| Component | Purpose |
|---|---|
| `local_image_server_configuration.dart` | Stores `baseUrl` + `apiKey` in flutter_secure_storage; Windows defaults/migrates the local server to `http://127.0.0.1:8765`, while Android retains the MagicDNS default |
| `local_image_server_upload_service.dart` | PUT `/api/images/{imageId}{extension}` with `X-API-Key` header; progress tracking; retry logic (rejected/retryable/uncertain); 25MB limit |
| `local_image_server_health_service.dart` | GET `/health`; validates server identity = "J&Sons local image server"; returns version |
| **Upload flow**: `ManagedImageStorage.copyToManagedStorage()` → `DatabaseHelper.insertLocalOrder()` with queue entry → `OfflineOrderSyncService.claimNextImageUpload()` → `uploadImage()` → `DatabaseHelper.saveLocalImageServerUploadResult()` (updates order + queue) → metadata sync to Firestore |

### Offline Synchronization (offline_order_sync_service.dart)
- **Trigger**: App start, connectivity change, periodic WorkManager task (15 min), manual retry
- **Order**: 1) Sync pending orders to Firestore 2) Sync uploaded image metadata 3) Upload pending images 4) Sync metadata again
- **Backoff**: Exponential (30s base, max 24h)
- **Background**: WorkManager periodic task with network constraint

### Retry Mechanisms
- **Images**: `markImageUploadFailed` → queue status `retryable`/`failed` → `claimNextImageUpload` respects `nextAttemptAt`
- **Orders**: `markOrderCloudSyncFailed` with `syncNextAttemptAt`
- **Metadata**: `markImageMetadataSyncFailed` with `metadataNextAttemptAt`
- **Manual**: `retryImageUpload(orderId)` resets status to `pending` with immediate `nextAttemptAt`

### PDF Generation (vendor_report_screen.dart)
- **Library**: `pdf` (pdf/widgets.dart) + `open_file` + `path_provider`
- **Features**: Vendor filtering, date filtering (fromDate/toDate), delivery status filter, analytics charts (fl_chart)
- **Output**: `vendor_report_{vendor}_{timestamp}.pdf` in Downloads (Android) or app documents

### Android Configuration
- **Package**: `flutter_application_1` (from pubspec.yaml)
- **Min SDK**: 21+ (from flutter requirements)
- **WorkManager**: Enabled for background sync
- **Permissions**: Camera, storage, network, location (for delivery proof)

---

## Development Rules

### 1. Preserve Existing Architecture
- Do not restructure the project unnecessarily.
- Do not rename existing files or classes without approval.
- Do not replace working implementations just to introduce a different approach.
- Prefer minimal, targeted changes.

### 2. Database Protection
- Do not modify existing SQLite schemas, tables, columns, migrations or stored records without explicit approval.
- Do not modify Firestore collections, documents or field structures without explicit approval.
- Preserve existing order, vendor and audit-history records.
- Never introduce duplicate orders through synchronization.

### 3. PDF Protection
- Preserve existing PDF generation logic.
- Preserve OpenPDF-related implementations and dependencies.
- Preserve PDF viewing, opening, sharing and downloading functionality.
- Do not remove existing PDF features when fixing unrelated issues.

### 4. Image Server Protection
- The application uses a Windows-based local image server.
- Preserve existing server communication and upload logic.
- Preserve image IDs, extensions and image references.
- Do not reintroduce Cloudinary unnecessarily.
- Do not change server endpoints or authentication without approval.
- Preserve existing retry and conflict-handling behaviour.

### 5. Existing Functionality
Never remove or weaken:
- Order management.
- Vendor management.
- Order history.
- Audit history.
- Image upload and retrieval.
- Offline functionality.
- Synchronization.
- Retry buttons and retry mechanisms.
- PDF generation and viewing.

### 6. UI Changes
- Make only the UI changes requested.
- Preserve existing business logic.
- Do not remove buttons or functionality during UI redesigns.
- Verify that existing actions remain accessible after UI modifications.

### 7. Development Workflow
For every task:
1. Understand the requested problem.
2. Inspect only the relevant files.
3. Trace the existing implementation.
4. Identify the actual cause of the problem.
5. Explain the proposed solution.
6. Identify files that need modification.
7. Wait for approval before implementation.
8. Implement the smallest possible change.
9. Run relevant tests.
10. Run Flutter analysis (`flutter analyze`).
11. Report modified files, test results and remaining issues.

### 8. Restrictions
- Never fabricate test results.
- Never claim something works without verification.
- Never silently ignore existing errors.
- Never delete existing functionality to make a test pass.
- Never modify unrelated files.
- Never make destructive database changes.
- Never expose API keys, passwords or authentication tokens.
- Never assume that a successful compilation means the application works correctly.

---

## Verification Commands

```bash
# Analyze code
flutter analyze

# Run tests
flutter test

# Check database version (via dart)
dart run -c lib/database/database_helper.dart

# Verify image server health
# (Use LocalImageServerHealthService.checkHealth())

# Check sync status
# (Use OfflineOrderSyncService.instance.imageStatusForOrder())
```

---

## File Creation/modification Date
Created: 2026-11-14
Last Updated: 2026-11-14