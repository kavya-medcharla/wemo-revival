# Wemo Revival for iPhone

Standalone SwiftUI project for iOS 17 or later. The phone talks directly to compatible Wemo light switches and dimmers over Wi-Fi. No Mac process, cloud account, Python runtime, or browser is required for light control. Apple signing is required for installation.

## Install on a personal iPhone

1. Install full Xcode compatible with your Mac and iPhone OS. Open it once to finish setup. Open Revival.xcodeproj.
2. Add your Apple Account to Xcode. Create ios/Signing.local.xcconfig next to Signing.xcconfig with the following two lines, using your own values. The local file is ignored. Keep personal settings out of project.pbxproj.

       DEVELOPMENT_TEAM = YOUR_TEAM_ID
       PRODUCT_BUNDLE_IDENTIFIER = com.example.YourUniqueApp

3. Connect your iPhone, trust the Mac, enable Developer Mode if prompted, select the iPhone as the run destination and press Run. See [Apple's device instructions](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices).
4. Join the home Wi-Fi, grant Local Network permission and pull down to refresh. Check the light readings before operating a switch. The app contains live controls. Opening it only reads states.
5. Disconnect the Mac and launch from the iPhone Home Screen. Free Personal Team signing expires after seven days and requires reinstalling. See [Apple membership comparison](https://developer.apple.com/support/compare-memberships/). This project is not an App Store distribution.

## Scope and privacy

The app starts empty and browses Bonjour HomeKit advertisements on the local network. It checks private IPv4 candidates for Wemo setup.xml and a supported light switch or dimmer with a binary control service. No Apple Home pairing or changes are needed. Models without Bonjour advertisements need a private IPv4 address under Manage lights. The app tries ports 49152–49155.

Use the gear to find devices, tap a device to give it a local nickname or swipe to forget it. A future scan may rediscover a forgotten device. Group two wall switches only when both operate one load. Ungroup to restore separate cards. Discovery merges by UDN and preserves offline devices, names and groups. A missing reading triggers rediscovery on refresh. If an older switch moves, enter its new IP manually.

The app saves its inventory in Application Support on the phone. The project includes no household defaults. The app checks identity before control and refuses conflicting pair readings. UDN checks prevent accidental mismatches but do not authenticate a device. Legacy SOAP uses plaintext HTTP. Use only on a trusted home network.

The iPhone app covers power, brightness, grouped lights and confirmed All Lights Off. It does not run or import Python schedules, timers, scenes or Wi-Fi setup. Existing Mac routines can still act independently while the Python control server runs.

## Verification from the repository root

    swiftc ios/Wemo.swift ios/Tests/Simulated.swift -o /tmp/revival-sim && /tmp/revival-sim
    swiftc ios/Wemo.swift ios/Tests/ReadOnly.swift -o /tmp/revival-read && /tmp/revival-read

The first uses fake SOAP responses. The second reads the real home inventory without sending any SetBinaryState requests. Neither test replaces testing the signed iOS app on a phone.
