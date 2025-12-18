//
//  SpeechesView.swift
//  Mi Speaks
//
//  Created by blaine on 7/28/23.
//


import SwiftUI

struct SpeechesView: View {

    @EnvironmentObject
    private var speechesManager: SpeechesManager

    @StateObject var spek: SpeakEasy

    @Binding var speechSelected: Bool
    @Binding var editText: Bool

    @Environment(\.dismiss) var dismiss
    
    var body: some View {
            VStack(alignment: .trailing, content: {
                Button {
                    let newSpeech = speechesManager.add(speech: "")
                    spek.speech = ""
                    spek.speechId = newSpeech.id
                    spek.playbackPosition = 0
                    // Force editor mode for new speeches
                    self.editText = true
                    self.speechSelected = false
                    dismiss()
                } label: {
                    Label("", systemImage: "plus").font(.title)
                }.padding(20)
                List {
                    ForEach(self.speechesManager.speeches) { speech in
                        Button {
                            let speechText = ADadta.shared.string("Mi-Speaks-Speech-" + speech.id.uuidString) ?? ""

                            // Always refresh, even if selecting the same speech
                            spek.speechId = speech.id
                            spek.playbackPosition = speech.playbackPosition

                            // Force update even if speech is the same by setting to empty first
                            if spek.speech == speechText && spek.speechId == speech.id {
                                // Same speech - force refresh by rebuilding
                                spek.speech = speechText
                                spek.setup()
                                spek.stop()
                            } else {
                                // Different speech - normal flow
                                spek.speech = speechText
                            }

                            // Show selected speech in reader mode
                            self.editText = false
                            self.speechSelected = true
                            dismiss()
                        } label: {
                            HStack {
                                let speechText = ADadta.shared.string("Mi-Speaks-Speech-" + speech.id.uuidString)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                                let displayText = speechText.isEmpty ? "Empty Speech" : (speechText.prefix(30) + (speechText.count > 30 ? "..." : ""))
                                Text(displayText).lineLimit(1).font(.title2).foregroundColor(.none)
                                Spacer()
                                Text(
                                    String(
                                        speech.playbackPercentage
                                    )
                                    +
                                    "%"
                                ).font(.title)
                            }
                        }.buttonStyle(.borderless)
                        .swipeActions {
                           Button(role: .destructive) {
                               speechesManager.remove(id: speech.id )
                               Swift.print("Deleting Speech")
                           } label: {
                               Label("Delete", systemImage: "trash")
                           }
                        }.contextMenu(ContextMenu(menuItems: {
                            Button(role: .destructive) {
                                speechesManager.remove(id: speech.id )
                                Swift.print("Deleting Speech")
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }))
                    }
                }
            }).onAppear() {
                self.speechesManager.restore()
            }
    }
}
