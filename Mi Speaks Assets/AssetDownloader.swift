import BackgroundAssets
// ExtensionKit, not the legacy plug-in kind: a Background Assets downloader is declared with
// `EXAppExtensionAttributes` and lives in the app's Extensions directory. Without this import the
// `@main` below is "cannot use static method 'main()' here", which surfaces only at archive time.
import ExtensionFoundation
import StoreKit

/// The Background Assets downloader extension for the Studio Voices model.
///
/// It has no behaviour of its own, and that is the design: adopting `StoreDownloaderExtension` opts
/// into the system's own downloader, which schedules Apple-hosted asset packs at install, at update
/// and in the background without this process doing anything. The framework requires the extension
/// to exist and to adopt the protocol — `AssetPackManager` states that not doing so is a programmer
/// error — so this file is the whole of it.
///
/// `shouldDownload` returns false deliberately. The model is 310 MB and most people never turn on
/// Studio Voices; it is fetched only when someone asks for it in the app, which calls
/// `ensureLocalAvailability` itself. Returning true here would spend 310 MB of someone's cellular
/// allowance on a feature they have not chosen.
@main
struct AssetDownloader: StoreDownloaderExtension {
    func shouldDownload(_ assetPack: AssetPack) -> Bool { false }
}
