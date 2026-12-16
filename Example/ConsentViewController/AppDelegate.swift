//
//  AppDelegate.swift
//  GDPRConsentViewController
//
//  Created by SourcePoint
//  Copyright (c) 2019 SourcePoint. All rights reserved.
//

// swiftlint:disable line_length

import ConsentViewController
import UIKit
import WebKit

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    // MARK: - UISceneSession Lifecycle (iOS 13+)

    @available(iOS 13.0, *)
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        // Called when a new scene session is being created.
        // Use this method to select a configuration to create the new scene with.
        return UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }

    @available(iOS 13.0, *)
    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {
        // Called when the user discards a scene session.
        // If any sessions were discarded while the application was not running, this will be called shortly after application:didFinishLaunchingWithOptions.
        // Use this method to release any resources that were specific to the discarded scenes, as they will not return.
    }

    // MARK: - Configuration

    /// Wipes everything the Didomi SDK (and the legacy SP SDK) persists in UserDefaults.
    /// Done synchronously at launch, before Didomi is initialized, so the next run starts without consent.
    /// Removes keys containing "IAB", containing "didomi" (case-insensitive) or starting with "sp".
    static func clearConsentUserDefaults() {
        let userDefaults = UserDefaults.standard
        userDefaults.dictionaryRepresentation().keys.filter { key in
            let lowercaseKey = key.lowercased()
            return key.contains("IAB") || lowercaseKey.contains("didomi") || lowercaseKey.hasPrefix("sp")
        }.forEach { userDefaults.removeObject(forKey: $0) }
        userDefaults.synchronize()
    }

    func resetStoredConfig() {
        Config.Keys.allCases.forEach { UserDefaults.standard.removeObject(forKey: $0.rawValue) }
    }

    func setArgs() {
        CommandLine
            .arguments
            .map { $0.dropFirst().split(separator: "=") }
            .reduce(into: [String: Any?]()) { result, current in
                if current.count == 2 {
                    let key = String(current[0])
                    let value = String(current[1])
                    result[key] = value
                }
            }
            .filter {
                Config.Keys.allCases.map({ $0.rawValue }).contains($0.key)
            }
            .forEach {
                UserDefaults.standard.set($0.value, forKey: $0.key)
            }
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        if CommandLine.arguments.contains("-cleanAppsData") {
            AppDelegate.clearConsentUserDefaults()
            // Web storage (cookies, local storage) outlives the data of the app, a consent of an earlier run would stay in it
            WKWebsiteDataStore.default().removeData(
                ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                modifiedSince: .distantPast
            ) {}
        }

        resetStoredConfig()
        setArgs()

        return true
    }

    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        if let scheme = url.scheme,
           scheme.localizedCaseInsensitiveCompare("exampleapp") == .orderedSame,
           let host = url.host, host.localizedCaseInsensitiveCompare("network") == .orderedSame {
            NotificationCenter.default.post(name: NSNotification.Name(rawValue: "wormholy_fire"), object: nil)
        }

        return true
    }

    func applicationWillResignActive(_ application: UIApplication) {
        // Sent when the application is about to move from active to inactive state. This can occur for certain types of temporary interruptions (such as an incoming phone call or SMS message) or when the user quits the application and it begins the transition to the background state.
        // Use this method to pause ongoing tasks, disable timers, and throttle down OpenGL ES frame rates. Games should use this method to pause the game.
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        // Use this method to release shared resources, save user data, invalidate timers, and store enough application state information to restore your application to its current state in case it is terminated later.
        // If your application supports background execution, this method is called instead of applicationWillTerminate: when the user quits.
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        // Called as part of the transition from the background to the inactive state; here you can undo many of the changes made on entering the background.
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        // Restart any tasks that were paused (or not yet started) while the application was inactive. If the application was previously in the background, optionally refresh the user interface.
    }

    func applicationWillTerminate(_ application: UIApplication) {
        // Called when the application is about to terminate. Save data if appropriate. See also applicationDidEnterBackground:.
    }
}
