import Foundation

/// A page's HTML as `PageText` (#103): one line per block, each the Jsoup-compatible text of
/// what lies between block boundaries, walking the same `HtmlTree` the microdata parser reads.
/// Pure. Android's `PageTextReader`, element list for element list.
///
/// Two marks for the on-device model and `PageRecipeCheck` (#271): a short list item is one line
/// even when a `<div>` or `<p>` sits inside it (a card's note: "100g butter" and "softened" are
/// one ingredient), and each section heading's line (`<h2>`–`<h6>`) is kept in `PageText.headings`,
/// so a heading the model picks can show as one. The text itself is left as written: marking
/// headings in the model's window made the 3B stand-in copy lines worse.
enum PageTextReader {

    /// Elements that end one line and start the next.
    private static let blocks: Set<String> = [
        "address", "article", "aside", "blockquote", "br", "dd", "details", "div", "dl", "dt",
        "fieldset", "figcaption", "figure", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr",
        "li", "main", "ol", "p", "pre", "section", "summary", "table", "td", "th", "tr", "ul",
    ]

    /// Elements whose text is never recipe text.
    private static let skipped: Set<String> = [
        "head", "script", "style", "noscript", "template", "svg", "iframe", "nav", "footer",
        "select", "textarea", "button", "title",
    ]

    /// Inside a list item, these don't end a line (#271).
    private static let joinedInItem: Set<String> = ["div", "p"]

    /// A list item longer than this is read block by block, as before (#271).
    private static let itemMax = 600

    /// Section headings, kept in `PageText.headings` (#271); `<h1>` is the page's title.
    private static let headings: Set<String> = ["h2", "h3", "h4", "h5", "h6"]

    /// How deep the walk goes; deeper content is read as one line.
    private static let maxDepth = 200

    /// Elements a recipe element's reading (`lines(tree:root:)`) also passes over: a form (a
    /// comment box, a newsletter sign-up) and an aside are never the recipe's own text.
    private static let skippedInRecipe: Set<String> = ["form", "aside"]

    /// The lines of `root` alone: a page's schema.org Recipe element that marks up nothing but its
    /// name (`MicrodataRecipeParser`), for `RecipeTextSplitter`. Read as `read` reads a page, except
    /// that a line that is nothing but link text ("View More Recipes", a share button) is left
    /// out, as are forms and asides.
    static func lines(tree: HtmlTree, root: Int) -> [String] {
        walk(tree: tree, root: root, recipe: true).lines
    }

    /// The lines under `root`, and which of them are section headings; `recipe`: see `lines`.
    private static func walk(tree: HtmlTree, root: Int, recipe: Bool) -> (lines: [String], headings: Set<String>) {
        var lines: [String] = []
        var headingLines = Set<String>()
        var run = ""
        // Whether the run holds text outside a link; only `recipe` reads it.
        var ownText = false
        func flush(heading: Bool = false) {
            let line = JsonLdRecipeParser.stripHtml(run)
            if !line.isEmpty && (!recipe || ownText) {
                lines.append(line)
                if heading { headingLines.insert(line) }
            }
            run = ""
            ownText = false
        }
        func walk(_ index: Int, depth: Int, inItem: Bool, inLink: Bool) {
            for child in tree.elements[index].children {
                switch child {
                case .text(let start, let end):
                    let text = tree.source(start, end)
                    run += text
                    // Jsoup's isBlank: decoded, nothing but whitespace (a no-break space too).
                    if recipe && !inLink && !ownText
                        && JsonLdRecipeParser.stripHtml(text).contains(where: { !$0.isWhitespace }) {
                        ownText = true
                    }
                case .element(let c):
                    let name = tree.elements[c].name
                    if skipped.contains(name) || recipe && skippedInRecipe.contains(name) { continue }
                    if depth >= maxDepth {
                        flush(); run = tree.text(of: c); ownText = true; flush()
                    } else if inItem && joinedInItem.contains(name) {
                        run += " "; walk(c, depth: depth + 1, inItem: true, inLink: inLink); run += " "
                    } else if blocks.contains(name) {
                        let item: Bool
                        switch name {
                        case "li": item = tree.text(of: c).utf16.count <= itemMax
                        case "ul", "ol": item = false
                        default: item = inItem
                        }
                        flush(); walk(c, depth: depth + 1, inItem: item, inLink: inLink); flush(heading: headings.contains(name))
                    } else {
                        walk(c, depth: depth + 1, inItem: inItem, inLink: inLink || name == "a")
                    }
                }
            }
        }
        walk(root, depth: 0, inItem: false, inLink: false)
        flush()
        return (lines, headingLines)
    }

    static func read(html: String, url: String) -> PageText {
        let tree = HtmlTree(html)
        let (lines, headingLines) = walk(tree: tree, root: 0, recipe: false)

        func first(_ test: (HtmlTree.Element) -> Bool) -> Int? { tree.elements.indices.first { test(tree.elements[$0]) } }
        func meta(_ property: String) -> String? {
            first { $0.name == "meta" && $0.attributes["property"] == property }
                .flatMap { tree.elements[$0].attributes["content"]?.kTrimmed }
                .flatMap { $0.isEmpty ? nil : $0 }
        }
        let h1 = first { $0.name == "h1" }.map { tree.text(of: $0) }.flatMap { $0.isEmpty ? nil : $0 }
        let titleElement = first { $0.name == "title" }.map { tree.text(of: $0) }.flatMap { $0.isEmpty ? nil : $0 }
        let image = WebImageUrl.of(meta("og:image").flatMap { URL(string: $0, relativeTo: URL(string: url))?.absoluteString })
        return PageText(
            title: h1 ?? meta("og:title") ?? titleElement,
            lines: lines,
            language: JsonLdRecipeParser.pageLanguage(html: html),
            image: image,
            headings: headingLines
        )
    }
}
