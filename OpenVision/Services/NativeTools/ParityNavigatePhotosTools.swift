// Nova - ParityNavigatePhotosTools.swift
// Route/Fahrzeit (Apple Karten, MapKit) und Fotos zählen (Photos-Framework, Freigabe erst beim ersten Gebrauch).

import Foundation
import UIKit
import MapKit
import Photos

struct ParityNavigateTool: NativeTool {
    let name = "navigate"
    let description = "Start a route in Apple Maps (action open) or only tell the travel time (action eta). mode: drive, walk or transit (public transport)."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "destination": ["type": "string", "description": "Address, place or city"],
            "mode": ["type": "string", "description": "drive, walk or transit"],
            "action": ["type": "string", "description": "open (default) or eta"]
        ],
        "required": ["destination"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        let dest = (args["destination"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dest.isEmpty else { return "Wohin soll es gehen?" }
        let mode = (args["mode"] as? String ?? "drive").lowercased()
        let wantsEta = (args["action"] as? String ?? "open").lowercased() == "eta"
        var etaText: String?
        if wantsEta { etaText = await Self.eta(to: dest, mode: mode) }
        if let t = etaText { return t }
        guard let url = ParityLogic.mapsURL(destination: dest, mode: mode) else { return "Das Ziel ist ungültig." }
        let ok = await ParityContacts.open(url)
        let how = mode == "walk" ? "zu Fuß" : mode == "transit" ? "mit Bus und Bahn" : "mit dem Auto"
        let note = wantsEta ? "Die Fahrzeit konnte ich nicht berechnen (Standortfreigabe?), die Route ist in Karten offen. " : ""
        return ok ? note + "Karten zeigt die Route nach \(dest) \(how)." : "Karten ließ sich nicht öffnen."
    }

    private static func eta(to destination: String, mode: String) async -> String? {
        let search = MKLocalSearch.Request()
        search.naturalLanguageQuery = destination
        guard let item = try? await MKLocalSearch(request: search).start().mapItems.first else { return nil }
        let request = MKDirections.Request()
        request.source = MKMapItem.forCurrentLocation()
        request.destination = item
        request.transportType = mode == "walk" ? .walking : mode == "transit" ? .transit : .automobile
        guard let eta = try? await MKDirections(request: request).calculateETA() else { return nil }
        let how = mode == "walk" ? "zu Fuß" : mode == "transit" ? "mit Bus und Bahn" : "mit dem Auto"
        return "Nach \(destination) brauchst du \(how) \(ParityLogic.travelText(seconds: eta.expectedTravelTime)), \(ParityLogic.distanceText(meters: eta.distance))."
    }
}

struct ParityPhotosTool: NativeTool {
    let name = "photos"
    let description = "Count photos in the user's library for a period (action count) or open the Photos app (action show). kind: all, screenshots, videos, favorites, selfies. start/end: YYYY-MM-DD, empty for everything."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": ["type": "string", "description": "count or show"],
            "kind": ["type": "string", "description": "all, screenshots, videos, favorites or selfies"],
            "start": ["type": "string", "description": "First day, YYYY-MM-DD"],
            "end": ["type": "string", "description": "Last day, YYYY-MM-DD"]
        ],
        "required": []
    ]

    func execute(args: [String: Any]) async throws -> String {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            return "Ich darf nicht in deine Fotos schauen. Erlaube es in den iPhone-Einstellungen."
        }
        let kind = (args["kind"] as? String ?? "all").lowercased()
        let start = args["start"] as? String ?? "", end = args["end"] as? String ?? ""
        let options = PHFetchOptions()
        if let (from, to) = ParityLogic.dayRange(start: start, end: end) {
            options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@", from as NSDate, to as NSDate)
        }
        let albums: [String: PHAssetCollectionSubtype] = ["screenshots": .smartAlbumScreenshots, "videos": .smartAlbumVideos,
                                                          "favorites": .smartAlbumFavorites, "selfies": .smartAlbumSelfPortraits]
        let album = albums[kind]
        var count = 0
        if let album {
            let collections = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: album, options: nil)
            if let c = collections.firstObject { count = PHAsset.fetchAssets(in: c, options: options).count }
        } else {
            count = PHAsset.fetchAssets(with: options).count
        }
        let what = ["screenshots": "Screenshots", "videos": "Videos", "favorites": "Favoriten", "selfies": "Selfies"][kind] ?? "Fotos und Videos"
        var text = "Das sind \(count) \(what) \(ParityLogic.periodText(start: start, end: end))."
        if status == .limited { text += " Nova sieht nur die Fotos, die du freigegeben hast." }
        if (args["action"] as? String ?? "count").lowercased() == "show", let url = URL(string: "photos-redirect://") {
            text += await ParityContacts.open(url) ? " Die Fotos-App ist offen; ich kann sie nicht auf den Zeitraum filtern." : " Die Fotos-App ließ sich nicht öffnen."
        }
        return text
    }
}
