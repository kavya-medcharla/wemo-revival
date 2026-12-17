# Wemo Revival for iPhone

The app controls lights directly over Wi-Fi. Requires iOS 17 or later and Xcode for installation.

1. Open [Revival.xcodeproj](Revival.xcodeproj) and sign in to Xcode with your Apple Account.
2. Create `ios/Signing.local.xcconfig` with your own values. Git ignores this file.

   ```xcconfig
   DEVELOPMENT_TEAM = YOUR_TEAM_ID
   PRODUCT_BUNDLE_IDENTIFIER = com.example.YourUniqueApp
   ```

3. Connect your iPhone, enable Developer Mode, select it in Xcode and press **Run**. [Apple’s installation guide](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)
4. Join home Wi-Fi and allow Local Network access. Open **Manage lights** to add a missing IP address, rename a device or group two switches wired to the same light.

The app discovers lights through Bonjour and saves settings on the phone. [Free Apple signing](https://developer.apple.com/support/compare-memberships/) expires after seven days and requires reinstalling.

[Testing and compatibility](../docs/compatibility.md) · [Project home](../README.md)
