//
//  HelpView.swift
//  Mi Speaks
//
//  Created by Blaine Miller on 7/17/23.
//

import SwiftUI

import MillerKit
struct HelpView: View {
    @State private var showStorage = false
    @State private var showPremium = false
    @EnvironmentObject private var entitlementManager: EntitlementManager
    @EnvironmentObject private var purchaseManager: PurchaseManager
#if DEBUG
    @State private var showStudioLab = false
#endif
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20, content: {
                Group{
                    Text("Helpful Tips")
                        .font(.largeTitle)
                    Divider()
                    Text("Mi Speaks is a simple app that lets you listen to written text.")
                    Text("It supports sharing spoken text as an audio file to other apps")
                    Text("You can also share Text, URLs, Adobe PDF files, and images with Mi Speaks from other application's share menus.")
                    Spacer(minLength: 20)
                    Text("Voices")
                        .font(.title)
                        .bold()
                    Divider()
                    Text("Studio Voices (Premium):")
                        .bold()
                    Text("Studio Voices are neural voices that run entirely on this device — far more natural than the built-in ones, and completely offline. They need a one-time download of about 325 MB, which includes all 28 voices.")
                    Text("Because they are generated rather than spoken live, Mi Speaks renders several minutes ahead while you read. That is why playback usually keeps going when the screen locks, and why a brand-new document takes a moment to get going.")
                    Text("Studio Voices do not need a connection at any point once that download is done — the limit is different. Generating them uses the graphics processor, and iOS does not allow that while an app is off screen, so Mi Speaks can only render while it is open and in front of you.")
                    Text("Prepare Full Document renders every sentence up front. After that there is nothing left to generate, so it plays to the end with the screen locked, in another app, or on a flight. Without it, playback continues only as far as Mi Speaks managed to render before you put the phone down.")
                    Spacer(minLength: 10)
                    Text("Download Additional Voices:")
                        .bold()
                    Text("To download more voices with different accents and quality levels:")
                    HStack {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("1. Open iOS Settings app")
                            Text("2. Go to Accessibility")
                            Text("3. Select Spoken Content")
                            Text("4. Tap Voices")
                            Text("5. Choose your language")
                            Text("6. Download Enhanced or Premium voices")
                        }
                        Spacer()
                    }
                    if let url = URL(string: "App-Prefs:root=ACCESSIBILITY") {
                        Link(destination: url) {
                            HStack {
                                Image(systemName: "gear")
                                Text("Open Settings")
                            }
                            .padding()
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(10)
                        }
                    }
                    Spacer(minLength: 10)
                    Text("Voice Quality Levels:")
                        .bold()
                    Text("• Compact: Smallest size, basic quality")
                    Text("• Enhanced: Medium size, good quality, natural sounding")
                    Text("• Premium: Largest size, highest quality, most natural speech patterns and prosody")
                    Text("Note: Enhanced and Premium voices require more storage (50-300 MB each) but provide significantly better audio quality.")
                    Text("Mi Speaks labels each voice with its quality and lists the best ones first, so you can always see which voice you are actually using. Tap Get Better Voices in the voice list for these steps again.")
                    Spacer(minLength: 20)
                    Text("Button Guide")
                        .font(.title)
                        .bold()
                    Divider()
                    HStack {
                        Image(systemName: "list.bullet.rectangle.portrait").frame(width: 75)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Saved Speeches (Premium Only)")
                                .bold()
                            Text("Opens your saved speeches library")
                            Text("Tap the + to create a new speech")
                            Text("Tap any speech to open it")
                            Text("Swipe left on a speech to delete it")
                        }
                    }
                }
                Group {
                    Divider()
                    HStack {
                        Image(systemName: "doc.richtext").frame(width: 75)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Import PDF")
                                .bold()
                            Text("Select a PDF file to extract and read the text from it")
                        }
                    }
                }
                Group {
                    Divider()
                    HStack {
                        Image(systemName: "text.viewfinder").frame(width: 75)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Scan Text from Images")
                                .bold()
                            Text("Select images to extract text using OCR (Optical Character Recognition)")
                        }
                    }
                    Divider()
                    HStack {
                        Image(systemName: "square.and.pencil").frame(width: 75)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Edit Mode")
                                .bold()
                            Text("Switch to editor to modify your text")
                            Text("Automatically jumps to your current playback position")
                        }
                    }
                    Divider()
                    HStack {
                        Image(systemName: "text.alignleft").frame(width: 75)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Reader Mode")
                                .bold()
                            Text("Switch to reader view with sentence highlighting")
                            Text("Syncs changes when switching from editor")
                        }
                    }
                    Divider()
                    HStack {
                        Image(systemName: "trash").frame(width: 75)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Clear Text")
                                .bold()
                            Text("Clear all text and start fresh")
                            Text("Switches to edit mode automatically")
                        }
                    }
                    Divider()
                    HStack {
                        Image(systemName: "play").frame(width: 75)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Play / Pause")
                                .bold()
                            Text("Start or resume reading the text")
                            Text("Tap again to pause playback")
                        }
                    }
                    Divider()
                    HStack {
                        Image(systemName: "voiceover").frame(width: 75)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Voice Selection")
                                .bold()
                            Text("Opens a list to choose from available voices on your device")
                            Text("Tap any voice to select it")
                            Text("Download more voices in Settings → Accessibility → Spoken Content → Voices")
                        }
                    }
                }
                Group {
                    Divider()
                    HStack {
                        Image(systemName: "gauge").frame(width: 75)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Playback Speed")
                                .bold()
                            Text("Adjust reading speed from 0.5x to 2.0x")
                            Text("Note: Speeds other than 1.0x require Premium")
                        }
                    }
                    Divider()
                    HStack {
                        Image(systemName: "bolt").frame(width: 75)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Turbo Mode (Premium Only)")
                                .bold()
                            Text("Activate Turbo mode to increase playback speed to 1.25x")
                        }
                    }
                    Divider()
                    HStack {
                        Image(systemName: "bolt.slash").frame(width: 75)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Deactivate Turbo Mode")
                                .bold()
                            Text("Return to normal playback speed")
                        }
                    }
                }
                Group {
                    Divider()
                    HStack {
                        Image(systemName: "stop").frame(width: 75)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Stop")
                                .bold()
                            Text("Stop reading and reset to beginning")
                            Text("Note: This will reset playback position but allows you to change the voice")
                        }
                    }
                    Divider()
                    HStack {
                        Image(systemName: "square.and.arrow.up").frame(width: 75)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Export Audio (Premium Only)")
                                .bold()
                            Text("Share the spoken text as an audio file to other apps")
                            if #available(iOS 17.0, *) {
                                Text("Note: Personal Voices cannot be exported for privacy reasons")
                            }
                        }
                    }
                    Divider()
                    HStack {
                        Image(systemName: "questionmark.circle").frame(width: 75)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Help")
                                .bold()
                            Text("Opens this help guide")
                        }
                    }
                }
                Group {
                    Spacer(minLength: 20)
                    Text("Features")
                        .font(.title)
                        .bold()
                    Divider()
                    Text("Share Extension:")
                        .bold()
                    Text("Share text, URLs, PDFs, or images with Mi Speaks from any app using the iOS share sheet")
                    Spacer(minLength: 10)
                    Text("Free vs Premium:")
                        .bold()
                    Text("• Free: read documents of any length, with up to \(FreeTier.savedSpeechLimit) saved in your library")
                    Text("• Premium: Studio Voices, unlimited library, every playback speed plus Turbo, audio export, and iCloud sync across iPhone, iPad and Apple Watch")
                }
                Group {
                    Spacer(minLength: 24)
#if DEBUG
                    // Developer-only: hear Studio Voices through the real
                    // engine and render-ahead buffer before they are wired
                    // into the reader. Compiled out of release builds.
                    //
                    // Presented as a sheet FROM HERE rather than handed back
                    // to ContentView: Help is itself a sheet, and dismissing
                    // one to ask the parent to open another is what leaves
                    // SwiftUI on a blank window-locking sheet.
                    Button {
                        showStudioLab = true
                    } label: {
                        Label("Studio Voices (developer)", systemImage: "waveform.circle")
                            .font(.body)
                    }
                    .accessibilityIdentifier("help.studioLab")
                    .padding(.vertical, 8)
                    Spacer(minLength: 16)
#endif
                    // Premium any time, not only behind a locked feature.
                    Button {
                        showPremium = true
                    } label: {
                        Label("Premium", systemImage: "crown")
                            .font(.body)
                    }
                    .accessibilityIdentifier("help.premium")
                    .padding(.vertical, 8)
                    Spacer(minLength: 16)
                    Button {
                        showStorage = true
                    } label: {
                        Label("Storage", systemImage: "internaldrive")
                            .font(.body)
                    }
                    .accessibilityIdentifier("help.storage")
                    .padding(.vertical, 8)
                    Spacer(minLength: 16)
                    Text("Feedback & Support")
                        .font(.title)
                        .bold()
                    Divider()
                    // Rows, not Sections: this screen is a ScrollView of plain
                    // views, and a SwiftUI Section renders as nothing outside a
                    // Form or List.
                    SupportRows(app: .miSpeaks)
                        .font(.body)
                    Spacer(minLength: 24)
                    Text("Enjoying Mi Speaks?")
                        .font(.title)
                        .bold()
                    Divider()
                    LoveThisAppRows(app: .miSpeaks)
                        .font(.body)
                }
            })
        }
        .accessibilityIdentifier("help.scroll")
        .padding()
            .font(.title)
            .sheet(isPresented: $showPremium) {
                PremiumView().environmentObject(entitlementManager).environmentObject(purchaseManager)
            }
            .sheet(isPresented: $showStorage) {
                NavigationStack {
                    StorageSettingsView()
                }
            }
#if DEBUG
            .sheet(isPresented: $showStudioLab) {
                NavigationStack { StudioVoiceLabView() }
            }
#endif
    }
}
