# Specification: Full Clean Rename — `Net-Route-Scout` -> `Route-Scout` (Option 2)

> **Prerequisite:** Rename the GitHub repository in GitHub Settings (`Settings -> General -> Repository name`) from `Net-Route-Scout` to `Route-Scout`, and update the local git remote:
> ```bash
> git remote set-url origin git@github.com:Tom-McGuire/Route-Scout.git
> ```

---

## 1. Naming Mapping

| Item | Old Value | New Value |
| :--- | :--- | :--- |
| **Display Name** | `Net Route Scout` | `Route Scout` |
| **Top Bar Title** | `Net Route Scout` | `Route Scout` |
| **GitHub Repo** | `Tom-McGuire/Net-Route-Scout` | `Tom-McGuire/Route-Scout` |
| **Dart Package (`pubspec.yaml`)** | `net_route_scout` | `route_scout` |
| **Executable / Binary Name** | `net_route_scout` | `route_scout` |
| **Linux / Android App ID** | `io.github.tommcguire.net_route_scout` | `io.github.tommcguire.route_scout` |
| **macOS Bundle ID** | `io.github.tommcguire.netRouteScout` | `io.github.tommcguire.routeScout` |
| **User Manual URL** | `.../Net-Route-Scout/blob/main/USER_MANUAL.pdf` | `.../Route-Scout/blob/main/USER_MANUAL.pdf` |

---

## 2. Implementation Checklist

1. **Dart Package & Imports**:
   - Update `name: route_scout` and `description` in `pubspec.yaml`.
   - Replace all `package:net_route_scout/` imports across `lib/` and `test/` with `package:route_scout/`.
   - Run `flutter pub get`.
2. **UI Branding, Exports & Documentation**:
   - Update `AppConstants.appTitle` in `lib/core/constants.dart` to `'Route Scout'`.
   - Update user-facing dialog strings in `lib/ui/view_models/topology_view_model.dart` (Locate ARP Scout dialog) and `lib/ui/views/widgets/l2_capture_permission_dialog.dart`.
   - Update exported JSON metadata `'app': 'Route Scout'` in `lib/data/services/export_service.dart`.
   - Update `README.md`, `INTER_APP_INTEGRATION_SPEC.md`, `docs/specs/*.md`, and `USER_MANUAL.pdf` / help link URL (`https://github.com/Tom-McGuire/Route-Scout/blob/main/USER_MANUAL.pdf`) if present.
3. **Desktop & Platform Packaging**:
   - **Linux**: `linux/CMakeLists.txt` (`BINARY_NAME`, `APPLICATION_ID`), `linux/runner/my_application.cc` (`gtk_header_bar_set_title`, `gtk_window_set_title`).
   - **Windows**: `windows/CMakeLists.txt` (`project(...)`, `BINARY_NAME`), `windows/runner/main.cpp` (window title), `windows/runner/Runner.rc` (`FileDescription`, `ProductName`, `InternalName`, `OriginalFilename`), and any `windows/installer/*.iss` if added.
   - **macOS**: `macos/Runner/Configs/AppInfo.xcconfig` (`PRODUCT_NAME`, `PRODUCT_BUNDLE_IDENTIFIER`) and `macos/Runner.xcodeproj/` (`net_route_scout.app` -> `route_scout.app`).
   - **Android / iOS / Web**: `android/app/src/main/AndroidManifest.xml`, `android/app/build.gradle.kts`, `ios/Runner/Info.plist`, `web/index.html`, `web/manifest.json`.
4. **CI / Release Workflows**:
   - Verify `.github/workflows/release.yml` (uses `${{ github.event.repository.name }}`, so renaming the GitHub repo automatically outputs `Route-Scout_windows_x64.zip`, `Route-Scout_linux_x64.tar.gz`, and `Route-Scout_macos.zip`).
5. **Network Suite Compatibility (`Net-App-Launcher`, `ARP Scout`, `network_suite_shared`)**:
   - Keep loopback IPC listener port `44101` unchanged for warm handoff.
   - Retain read-fallback for legacy `~/.net_route_scout/suite_config.json` in `lib/data/services/inter_app_launcher.dart`.
   - Update `Net-App-Launcher` and `ARP Scout` executable lookup lists to discover `route_scout` (with fallback to `net_route_scout` if needed).
   - Decide whether to keep `AppConstants.sourceAppName = 'net-route-scout'` or update to `'route-scout'` in `SharedDeviceDatabase`.
6. **Verification**:
   - Search codebase for remaining `net_route_scout` / `Net Route Scout` strings.
   - Run `flutter analyze` and `flutter test` with zero errors.
