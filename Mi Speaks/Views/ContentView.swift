//
//  ContentView.swift
//  Mi Speaks
//
//  Created by Blaine Miller on 7/15/23.
//

import SwiftUI
import PhotosUI

struct ContentView: View {
    @Environment(\.scenePhase) var scenePhase
    
    @EnvironmentObject
    private var entitlementManager: EntitlementManager
    
    @StateObject var spek: SpeakEasy = SpeakEasy()
    var prep: Preparations = Preparations()
    @State private var selectedItems = [PhotosPickerItem]()
    @State private var selectedImages = [Image]()
    @State var showHelp = false
    @State var openFile = false
    @State var editText = false
    @State var showPremium = false
    @State var textHeight = 0
    @SceneStorage("ContentView.selectedVoice") private var selectedVoiceName: String = SpeakEasy().voiceNames.first!
    
    var body: some View {
        VStack {
            HStack {
                Image(
                    uiImage: #imageLiteral(resourceName: "Logo.png")).resizable().scaledToFit()
                    .frame(maxWidth: 75)
                Text("Mi Speaks")
                    .font(.largeTitle)
            }
            .font(.title)
            HStack {
                Spacer()
                Button {
                    self.openFile.toggle()
                } label: {
                    Image(systemName: "doc.plaintext")
                }
                Spacer()
                PhotosPicker(
                    selection: $selectedItems,
                    matching: .images,
                    photoLibrary: .shared()
                ) {
                    Image(systemName: "photo.on.rectangle")
                }
                Spacer()
                Button {
                    spek.speech = ""
                } label: {
                    Image(systemName: "bin.xmark")
                }
                Spacer()
            }
            .font(.title)
            if !self.editText && !spek.speech.isEmpty {
                ScrollViewReader { (proxy: ScrollViewProxy) in
                    ScrollView {
                        Text(spek.attributedSpeech!).highPriorityGesture(TapGesture(count: 1).onEnded({ _ in
                            if !spek.isSpeaking && !spek.isPaused {
                                self.editText = true
                            }
                        }))
                        .overlay {
                            VStack {
                                ForEach(0..<1000) { i in
                                    Spacer().frame(minHeight:0).id(i)
                                }
                            }
                        }
                    }.onChange(of: spek.playbackPosition) { position in
                        withAnimation {
                            proxy.scrollTo(position, anchor: .center)
                        }
                    }
                }
            } else {
                TextField("What would you like to say?", text: $spek.speech, axis: .vertical)
                    .font(.title)
                .textFieldStyle(.roundedBorder)
                .frame(maxHeight: .infinity)
            }
            HStack {
                Button(action: {
                    if spek.isSpeaking {
                        spek.pause()
                    } else if spek.isPaused {
                        spek.resume()
                    } else {
                        self.editText = false
                        spek.speak(selectedVoiceName)
                    }
                }, label: {
                    Image(systemName: spek.isSpeaking ? "pause" : "play")
                })
                
                if spek.isSpeaking || spek.isPaused {
                    Spacer()
                    Button(action: {
                        spek.stop()
                    }, label: {
                        Image(systemName: "stop")
                    })
                } else {
                    Spacer()
                    Button(action: {
                        if !entitlementManager.hasPremium {
                            showPremium = true
                            return
                        }
                        spek.turbo.toggle()
                    }, label: {
                        Image(systemName: spek.turbo ? "bolt.slash" : "bolt")
                    })
                    Spacer()
                    Button(action: {
                        if !entitlementManager.hasPremium {
                            showPremium = true
                            return
                        }
                        spek.share(
                            selectedVoiceName,
                            fileURL: FileManager().temporaryDirectory.appendingPathComponent("Mi-Speaks-" + Date().ISO8601Format().replacingOccurrences(of: ":", with: "-") + ".caf")
                        )
                    }, label: {
                        Image(systemName: "square.and.arrow.up")
                    })
                    Spacer()
                    Picker("Pick A Voice", selection: $selectedVoiceName) {
                        ForEach(spek.voiceNames, id: \.self) {
                            Text($0)
                        }
                    }
                }
                
                Button {
                    self.showHelp.toggle()
                } label: {
                    Image(systemName: "questionmark.circle")
                }
            }
            .font(.title)
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                spek.processSpeechQueue()
            } else if newPhase == .inactive {
            } else if newPhase == .background {
            }
        }
        .sheet(isPresented: $showPremium, content: {
            PremiumView()
        })
        .onChange(of: entitlementManager.hasPremium) { hasPremium in
            if hasPremium {
                showPremium = false
            }
        }
        .sheet(isPresented: $showHelp, content: {
            HelpView()
        })
        .alert(isPresented: $spek.isShowingSpeakingErrorAlert) {
            Alert(title: Text(spek.errorDescription ?? "An unknown error occurred, try again later. If the issue persists email support@millers.cloud"))
        }
        .fileImporter( isPresented: $openFile, allowedContentTypes: [.pdf], allowsMultipleSelection: false, onCompletion: {
            (result) in
            switch result {
            case .success(let url):
                spek.speech = prep.pdf(file: url.first!)
            case .failure(let error):
                print(error)
            }
        })
        .onChange(of: selectedItems) { _ in
            Task {
                spek.speech = ""
                for item in selectedItems {
                    await withCheckedContinuation { continuation in
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self), let uiImage = UIImage(data: data), let image = uiImage.cgImage {
                                prep.image(image) { text in
                                    spek.speech += text
                                    continuation.resume()
                                }
                            }
                        }
                    }
                }
            }
        }
        .onChange(of: spek.speech) { _ in
            if !entitlementManager.hasPremium && spek.speech.count > 255 {
                spek.speech = String(spek.speech[...spek.speech.index(spek.speech.startIndex, offsetBy: 254)])
                self.showPremium = true
            }
            self.editText = true
            spek.setup()
            spek.stop()
        }
        .padding()
        .tint(.accentColor)
    }
}

struct TextViewWrapper: UIViewRepresentable {
    var attributedText: NSAttributedString
    
    func makeUIView(context: Context) -> UITextView {
        let uiView = UITextView()

        uiView.backgroundColor = .clear
        uiView.textContainerInset = .zero
        uiView.isEditable = false
        uiView.isScrollEnabled = false
        uiView.textContainer.lineFragmentPadding = 0
        
        return uiView
    }
    
    func updateUIView(_ uiView: UITextView, context: Context) {
        uiView.attributedText = attributedText
    }
}

#Preview {
    ContentView()
}
