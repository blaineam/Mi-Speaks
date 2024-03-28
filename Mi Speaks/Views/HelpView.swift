//
//  HelpView.swift
//  Mi Speaks
//
//  Created by Blaine Miller on 7/17/23.
//

import SwiftUI

struct HelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20, content: {
                Group{
                    Text("Helpful Tips")
                        .font(.largeTitle)
                    Divider()
                    Text("Mi Speaks is a simple app that lets you listen to written text.")
                    Text("It supports sharing spoken text as an audio file to other apps")
                    Text("You can select many voices that are downloaded to your device from System Settings")
                    Text("You can also share Text, Adobe PDF files, and images with Mi Speaks from other application's share menus.")
                    Spacer(minLength: 20)
                    Text("Button Guide: ")
                    Divider()
                    HStack {
                        Image(systemName: "folder").frame(width: 75)
                        VStack(alignment: .leading, spacing: 20) {
                            Text("Opens saved speeches")
                            Text("Tap the + to add a new speech")
                            Text("Tap a speech to open it")
                            Text("Swipe a speech to delete it")
                        }
                    }
                }
                Group {
                    Divider()
                    HStack {
                        Image(systemName: "doc.plaintext").frame(width: 75)
                        Text("Select a PDF file to read the text from")
                    }
                }
                Group {
                    Divider()
                    HStack {
                        Image(systemName: "photo.on.rectangle").frame(width: 75)
                        Text("Select images to read the text from")
                    }
                    Divider()
                    HStack {
                        Image(systemName: "bin.xmark").frame(width: 75)
                        VStack(alignment: .leading, spacing: 20) {
                            Text("Clear your text of the currently displayed speech")
                        }
                    }
                    Divider()
                    HStack {
                        Image(systemName: "play").frame(width: 75)
                        Text("Start or Resume reading the text in the app")
                    }
                    Divider()
                    HStack {
                        Image(systemName: "bolt").frame(width: 75)
                        Text("Active Turbo mode to increase playback speed")
                    }
                    Divider()
                    HStack {
                        Image(systemName: "bolt.slash").frame(width: 75)
                        Text("Deactive Turbo mode to reset playback speed")
                    }
                }
                Group {
                    Divider()
                    HStack {
                        Image(systemName: "stop").frame(width: 75)
                        VStack(alignment: .leading, spacing: 20) {
                            Text("Stop reading the text in the app")
                            Text("Note: This will loose track of playback position, but will allow you to change the readers voice")
                        }
                    }
                    Divider()
                    HStack {
                        Image(systemName: "square.and.arrow.up").frame(width: 75)
                        VStack(alignment: .leading, spacing: 20) {
                            Text("Share the spoken text as an audio file")
                            if #available(iOS 17.0, *) {
                                Text("Note: Personal Voices are prevented from using this feature")
                            }
                        }
                    }
                }
            })
        }.padding()
            .font(.title)
    }
}
