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
    
    @Environment(\.dismiss) var dismiss
    
    var body: some View {
            VStack(alignment: .trailing, content: {
                Button {
                    let newSpeech = speechesManager.add(speech: "")
                    spek.speech = ""
                    spek.speechId = newSpeech.id
                    spek.playbackPosition = 0
                    // Don't set speechSelected = true for new speeches
                    // This allows the user to start in editor mode
                    dismiss()
                } label: {
                    Label("", systemImage: "plus").font(.title)
                }.padding(20)
                List {
                    ForEach(self.speechesManager.speeches) { speech in
                        Button {
                            spek.speech = (ADadta.shared.string("Mi-Speaks-Speech-" + speech.id.uuidString) ?? "")
                            spek.playbackPosition = speech.playbackPosition
                            spek.speechId = speech.id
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
