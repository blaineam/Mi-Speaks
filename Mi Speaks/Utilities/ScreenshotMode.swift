//
//  ScreenshotMode.swift
//  Mi Speaks
//
//  The gated App Store screenshot flow for the phone and iPad, mirroring the
//  watch app's `WatchScreenshotMode`.
//
//  Launching with
//    -MiSpeaksScreenshotScene <editor|voices|page|chapters>
//  (or the older `-MiSpeaksScreenshotMode`, which means `editor`) stages a
//  fictional document instead of whatever the person using the device has
//  saved, and opens the surface being captured. Nothing here runs unless one
//  of those arguments is present, and the parts that change what the app
//  believes it owns — the Premium entitlement — are additionally inside
//  `#if targetEnvironment(simulator)`, so no launch argument can unlock a
//  build that is on somebody's phone.
//
//  The PDF scenes need a real PDF: page view draws actual pages and
//  `PDFPage.selection(for:)` decides where the highlight goes, so there
//  is no way to fake it from text. One is drawn here at launch and imported
//  through `PDFImporter` exactly as a user's book would be — the chapter list
//  in the capture is the real font-size heading detection running on it, not a
//  hand-written list.
//

import Foundation
import PDFKit
import UIKit

enum ScreenshotMode {

    enum Scene: String {
        /// The editor with sample copy — the hero shot.
        case editor
        /// The voice picker, open on the Studio Voices section.
        case voices
        /// A book on its own page, with the spoken word lit up.
        case page
        /// The chapter list over the page view.
        case chapters
        /// The Miller Suite paywall on its own, for the store review screenshot.
        case paywall
    }

    static var scene: Scene? {
        let args = ProcessInfo.processInfo.arguments
        if let flag = args.firstIndex(of: "-MiSpeaksScreenshotScene"),
           args.indices.contains(flag + 1),
           let scene = Scene(rawValue: args[flag + 1]) {
            return scene
        }
        return args.contains("-MiSpeaksScreenshotMode") ? .editor : nil
    }

    static var isActive: Bool { scene != nil }

    /// Whether the staged Premium entitlement applies. Simulator-only: the
    /// screenshots are captured there, and a launch argument that granted
    /// Premium anywhere else would be a way around the paywall.
    static var grantsPremium: Bool {
        #if targetEnvironment(simulator)
        return isActive
        #else
        return false
        #endif
    }

    /// The voice the captures are taken with, so the Studio surfaces — the
    /// prepare row, the picker's checkmark — are the ones on screen.
    static let voice = StudioVoice.default

    /// Fictional sample copy for the editor. Never the user's own text.
    static var sampleCopy: String {
        String(localized: "Mi Speaks turns any text into natural, lifelike speech. Paste an article, a book chapter, or your own notes — choose a voice you love, press play, and listen hands-free on the go. Adjust the speed and pitch to taste, then export to an audio file and take your words anywhere.")
    }

    // MARK: - The demo book

    /// Fixed so a relaunch finds the document already staged.
    static let demoSpeechID = UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000001")!

    /// The word painted on the page. Chosen because its first appearance is on
    /// the opening page. Localized with the opening page it sits on — each
    /// translation's word is the one that page's body contains.
    static var highlightedWord: String {
        String(localized: "lighthouse", comment: "Screenshot demo book: the word highlighted on the opening page. Must appear in the translated opening page.")
    }

    struct StagedBook {
        let text: String
        let structure: PDFStructure
        /// Range of `highlightedWord` in `text`, for the page highlight.
        let highlight: NSRange
    }

    /// Draw the demo book, import it the way a picked file is imported, and
    /// hand back what the reader needs to show it mid-read.
    static func stageBook() -> StagedBook? {
        let data = renderBookPDF()
        guard let document = PDFDocument(data: data),
              let imported = PDFImporter.load(document)
        else { return nil }

        try? PDFStore.save(
            data: data, structure: imported.structure, for: demoSpeechID
        )

        let found = (imported.text as NSString).range(of: highlightedWord)
        // Fall back to the first word of the body rather than no highlight at
        // all: a page view with nothing lit up is not the feature.
        let highlight = found.location == NSNotFound
            ? NSRange(location: 0, length: 0)
            : found
        return StagedBook(
            text: imported.text, structure: imported.structure, highlight: highlight
        )
    }

    // MARK: - PDF drawing

    private static let pageSize = CGSize(width: 432, height: 648)   // 6 × 9 inches
    private static let margin: CGFloat = 54

    /// One page each: the chapter it opens, if any, and its body text. Laid
    /// out a page at a time rather than reflowed, so the capture is identical
    /// every run.
    ///
    /// What the captures show is localized: the six chapter titles (the
    /// chapter list), the chapter labels, and the opening page (the page
    /// scene). A German listing showing an English book looked untranslated
    /// whatever the app's own chrome did. The later pages are never on screen
    /// and stay English.
    private static var pages: [(chapter: (number: Int, title: String)?, body: String)] {
        [
        ((1, String(localized: "The Lantern Coast", comment: "Screenshot demo book: chapter 1 title.")),
         String(localized: "The road down to the water had not changed in thirty years, which was how Ines knew the town had been waiting for her.\n\nShe parked where the asphalt gave out and walked the rest, past the boatyard with its hulls up on blocks, past the shuttered ice house, past the place where the bakery used to be and where somebody had painted a mural of it instead. The air smelled of diesel and kelp and, faintly, of bread, which she decided was memory rather than fact.\n\nAt the end of the point stood the lighthouse, white and patient, exactly as tall as it had always been. Her grandmother had kept it for forty-one years and had never once described the work as lonely. \"The light is company,\" she used to say, \"and the sea is conversation.\"", comment: "Screenshot demo book: the opening page, shown in the App Store screenshots. Keep the blank lines between paragraphs.")),
        (nil,
         """
         Ines let herself in with a key that had lived in her coat pocket for a decade, waiting for a door.

         Inside, the stairs went up in a spiral so tight it felt like being wound. Ninety-eight steps. She had counted them as a child every summer, and the number had never changed, though the child had. At the top, the lamp room was full of afternoon, and the great glass lens sat in its cradle throwing small rainbows on the floorboards.

         There was a logbook on the desk, open, a pen laid across it. The last entry was in her grandmother's hand and dated the week she died. Wind west, it said. Visibility good. All well.

         Ines sat down on the little stool that had always been too low, and read it four times.
         """),
        ((2, String(localized: "What the Keeper Wrote", comment: "Screenshot demo book: chapter 2 title.")),
         """
         The logbooks filled two shelves and went back further than the town's own records, which the historical society would have found interesting if the historical society had ever asked.

         Her grandmother's handwriting occupied the last eleven volumes. It began small and careful and grew looser and more confident over the decades, the way a signature does. She had written down the weather every day without exception, and in the margins, with no apparent sense that she was doing anything unusual, she had written down everything else.

         A whale in October, close enough to hear breathing. A freighter that answered her light with its horn, twice, like a greeting. The winter the ice came all the way in and the bay went silent for eleven days.
         """),
        (nil,
         """
         And the names. Dozens of them, hundreds, spread across the decades — everyone who had ever climbed those ninety-eight steps to see what was at the top.

         Ines found her own, at eight years old, in a list under the heading VISITORS, SUMMER. Next to it, in smaller letters, her grandmother had added: asked good questions.

         She put the book down and looked out at the water for a long time. The light came on behind her at its appointed minute, without being asked, the way it had every evening for a hundred and six years, and swung its slow arm out over the sea.
         """),
        ((3, String(localized: "The Hardware Store", comment: "Screenshot demo book: chapter 3 title.")),
         """
         Marisol had run the hardware store since before Ines could see over the counter, and she conducted business the way a harbour pilot conducts a ship: slowly, without apparent effort, and with total authority.

         "You're staying," she said. It was not a question, and Ines did not treat it as one.

         They went through the inventory of what the lighthouse would need, which Marisol had evidently been keeping in her head for some time. Bulbs. A dehumidifier for the lower room. Sash cord, because the windows had been painted shut since the nineties and somebody ought to do something about that.
         """),
        (nil,
         """
         "And chairs," Marisol said. "If people are coming up, they'll want to sit."

         "Who said people are coming up?"

         Marisol looked at her with the particular patience of someone who has watched a plan form in another person before that person noticed it forming.

         "You've been carrying those books around town for four days," she said. "You've shown them to the postmaster, the ferry crew, and two separate strangers at the gas pump. Either you're starting something or you need a better hobby."
         """),
        ((4, String(localized: "Ninety-Eight Steps", comment: "Screenshot demo book: chapter 4 title.")),
         """
         The work took six weeks and everybody in town found a reason to be part of it.

         The ferry crew brought paint. The school sent eleven children with brushes and an art teacher who had strong opinions about the trim colour and turned out to be right. Somebody's cousin who did floors came down for a weekend and stayed for four, and when Ines tried to pay him he looked genuinely insulted.

         The windows opened on the second Tuesday in May, all of them at once, and the lamp room filled with air that had been waiting outside for thirty years.
         """),
        (nil,
         """
         The reading room opened without ceremony, because Ines could not think of a ceremony that would not have embarrassed her grandmother.

         She simply unlocked the door one evening at six and left it that way. By seven there were nine people up there, which is more than the lamp room comfortably holds, and somebody had brought a thermos, and the noise of it came down the spiral stairs like weather.

         She stood at the bottom and listened to a building that had been quiet for a very long time.
         """),
        ((5, String(localized: "Visibility Good", comment: "Screenshot demo book: chapter 5 title.")),
         """
         The current volume lives on the desk where the last one was, open, with a pen laid across it.

         People write in it. That was the part Ines had not been sure about — whether anyone would, whether it would feel like homework. It does not. The entries are short and strange and frequently very good.

         A fisherman recorded the exact colour of the water on a Tuesday in March and got it right. A boy of about ten drew a whale, in pen, with great confidence and questionable anatomy, and signed it. A woman wrote four words about her father and then nothing else, and Ines has never asked.
         """),
        (nil,
         """
         The weather still goes in every day, first line, in Ines's hand. That has not changed and will not.

         What changed is everything under it. The margins have filled up again the way they used to, with the ordinary, unrepeatable business of a town that has somewhere to put it.

         On the first anniversary, three hundred and some people climbed the stairs — not at once, the stairs would not have it, but across one long bright Saturday, in a queue that reached down the point and did not seem to mind.
         """),
        ((6, String(localized: "All Well", comment: "Screenshot demo book: chapter 6 title.")),
         """
         Her grandmother never called it a legacy and would have found the word funny.

         What she called it was the work: winding the mechanism, cleaning the lens, writing down the weather. Small, repeated, unglamorous things done at the same hour for forty-one years until they added up to something nobody could have built on purpose.

         Ines understands this now in a way she did not at eight, or at twenty-eight, standing in a lamp room full of other people's handwriting.
         """),
        (nil,
         """
         The light comes on at its appointed minute. It is automatic and has been for decades; it does not require her, and never did.

         But somebody has to be there when the ferry crew wants to know what the wind did overnight, and somebody has to find the pen when a ten-year-old wants to draw a whale, and somebody has to write the first line.

         So at the end of the day she climbs the ninety-eight steps, which is the same number it has always been, and writes it down.

         Wind west. Visibility good. All well.
         """),
        ]
    }

    private static func renderBookPDF() -> Data {
        let bounds = CGRect(origin: .zero, size: pageSize)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        return renderer.pdfData { context in
            for (number, page) in pages.enumerated() {
                context.beginPage()
                var y = margin
                let width = pageSize.width - margin * 2

                if let chapter = page.chapter {
                    y += 48
                    y = draw(
                        // Localized with the titles: this label is on the page
                        // scene of every locale's captures.
                        chapterLabel(chapter.number),
                        at: CGPoint(x: margin, y: y), width: width,
                        font: .systemFont(ofSize: 11, weight: .regular),
                        design: .serif, spacing: 3, colorAlpha: 0.55, centered: true
                    )
                    y += 10
                    // Set well above the body: the importer detects chapters by
                    // font size, so this is what puts them in the chapter list.
                    y = draw(
                        chapter.title, at: CGPoint(x: margin, y: y), width: width,
                        font: .systemFont(ofSize: 25, weight: .regular),
                        design: .serif, spacing: 0, colorAlpha: 0.92, centered: true
                    )
                    y += 26
                }

                for paragraph in page.body.components(separatedBy: "\n\n") {
                    let text = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    y = draw(
                        text, at: CGPoint(x: margin, y: y), width: width,
                        font: .systemFont(ofSize: 12.5, weight: .regular),
                        design: .serif, spacing: 0, colorAlpha: 0.88, centered: false
                    )
                    y += 12
                }

                // Folio, deliberately smaller than the body so it can never be
                // mistaken for a heading.
                _ = draw(
                    "\(number + 1)",
                    at: CGPoint(x: margin, y: pageSize.height - margin + 12),
                    width: width,
                    font: .systemFont(ofSize: 9, weight: .regular),
                    design: .serif, spacing: 0, colorAlpha: 0.45, centered: true
                )
            }
        }
    }

    /// Draw a block and return the y below it.
    private static func draw(
        _ text: String,
        at origin: CGPoint,
        width: CGFloat,
        font: UIFont,
        design: UIFontDescriptor.SystemDesign,
        spacing: CGFloat,
        colorAlpha: CGFloat,
        centered: Bool
    ) -> CGFloat {
        let resolved = font.fontDescriptor.withDesign(design)
            .map { UIFont(descriptor: $0, size: font.pointSize) } ?? font
        let style = NSMutableParagraphStyle()
        style.alignment = centered ? .center : .justified
        style.lineSpacing = 4.5
        style.firstLineHeadIndent = centered ? 0 : 16
        let attributed = NSAttributedString(string: text, attributes: [
            .font: resolved,
            .foregroundColor: UIColor.black.withAlphaComponent(colorAlpha),
            .paragraphStyle: style,
            .kern: spacing,
        ])
        // Finite heights, not `.greatestFiniteMagnitude`: an effectively
        // infinite rect makes Core Graphics drop line fragments — it showed up
        // as one line missing from the middle of a paragraph.
        let available = CGSize(width: width, height: pageSize.height * 4)
        let measured = attributed.boundingRect(
            with: available, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
        )
        let height = ceil(measured.height)
        attributed.draw(
            with: CGRect(origin: origin, size: CGSize(width: width, height: height)),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        return origin.y + height
    }

    private static func chapterLabel(_ number: Int) -> String {
        switch number {
        case 1: return String(localized: "Chapter One", comment: "Screenshot demo book: label above chapter 1's title.")
        case 2: return String(localized: "Chapter Two", comment: "Screenshot demo book: label above chapter 2's title.")
        case 3: return String(localized: "Chapter Three", comment: "Screenshot demo book: label above chapter 3's title.")
        case 4: return String(localized: "Chapter Four", comment: "Screenshot demo book: label above chapter 4's title.")
        case 5: return String(localized: "Chapter Five", comment: "Screenshot demo book: label above chapter 5's title.")
        case 6: return String(localized: "Chapter Six", comment: "Screenshot demo book: label above chapter 6's title.")
        default: return "\(number)"
        }
    }
}
