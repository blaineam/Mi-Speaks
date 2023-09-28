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
                    spek.speech = newSpeech.manuscript
                    spek.speechId = newSpeech.id
                    self.speechSelected = true
                    dismiss()
                } label: {
                    Label("", systemImage: "plus").font(.title)
                }.padding(20)
                List {
                    ForEach(self.speechesManager.speeches) { speech in
                        Button {
                            spek.speech = speech.manuscript
                            spek.playbackPosition = speech.playbackPosition
                            spek.speechId = speech.id
                            self.speechSelected = true
                            dismiss()
                        } label: {
                            HStack {
                                Text(speech.manuscript.prefix(30) + (speech.manuscript.count > 30 ? "..." : "")).font(.title2).foregroundColor(.none)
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
                               print("Deleting Speech")
                           } label: {
                               Label("Delete", systemImage: "trash")
                           }
                        }
                    }
                }
            })
    }
}
