import Foundation

public struct EPUBCompilerInput: Sendable {
    public let title: String
    public let articles: [NewsletterArticle]
    public let coverJPEG: Data
    public let bundledImages: [BundledEPUBImage]
    public let bookID: String
    public let createdAt: Date

    public init(
        title: String,
        articles: [NewsletterArticle],
        coverJPEG: Data,
        bundledImages: [BundledEPUBImage] = [],
        bookID: String = UUID().uuidString,
        createdAt: Date = Date()
    ) {
        self.title = title
        self.articles = articles
        self.coverJPEG = coverJPEG
        self.bundledImages = bundledImages
        self.bookID = bookID
        self.createdAt = createdAt
    }
}

public enum EPUBBuilderError: Error, LocalizedError {
    case noArticles

    public var errorDescription: String? {
        switch self {
        case .noArticles:
            return "Cannot build an EPUB with zero articles."
        }
    }
}

public enum EPUBBuilder {
    public static func buildAsync(input: EPUBCompilerInput, session: URLSession = .shared) async throws -> Data {
        guard !input.articles.isEmpty else {
            throw EPUBBuilderError.noArticles
        }
        let bundled = await EPUBImageBundler.bundle(articles: input.articles, fetchRemote: true, session: session)
        let updatedInput = EPUBCompilerInput(
            title: input.title,
            articles: bundled.articles,
            coverJPEG: input.coverJPEG,
            bundledImages: bundled.images,
            bookID: input.bookID,
            createdAt: input.createdAt
        )
        return try build(input: updatedInput)
    }

    public static func build(input: EPUBCompilerInput) throws -> Data {
        guard !input.articles.isEmpty else {
            throw EPUBBuilderError.noArticles
        }

        let resolvedArticles: [NewsletterArticle]
        let resolvedImages: [BundledEPUBImage]
        if input.bundledImages.isEmpty {
            let offline = EPUBImageBundler.bundleOffline(articles: input.articles)
            resolvedArticles = offline.articles
            resolvedImages = offline.images
        } else {
            resolvedArticles = input.articles
            resolvedImages = input.bundledImages
        }

        // Group articles by publication (preserving newest-first within each group)
        let grouped = groupByPublication(resolvedArticles)

        var entries: [ZipEntry] = []

        // 1. Uncompressed mimetype MUST be first
        entries.append(ZipEntry(
            path: "mimetype",
            data: Data("application/epub+zip".utf8),
            compress: false
        ))

        // 2. META-INF/container.xml
        entries.append(ZipEntry(
            path: "META-INF/container.xml",
            data: Data(containerXML.utf8)
        ))

        // 3. OEBPS/styles/epub.css
        entries.append(ZipEntry(
            path: "OEBPS/styles/epub.css",
            data: Data(eInkCSS.utf8)
        ))

        // 4. OEBPS/cover.jpg & OEBPS/cover.xhtml
        entries.append(ZipEntry(
            path: "OEBPS/cover.jpg",
            data: input.coverJPEG,
            compress: false // JPEG is already compressed
        ))
        entries.append(ZipEntry(
            path: "OEBPS/cover.xhtml",
            data: Data(coverXHTML(title: input.title).utf8)
        ))

        // 5. Article XHTML files (ordered by publication group)
        struct IndexedArticle {
            let itemID: String
            let href: String
            let article: NewsletterArticle
        }

        var indexedByPublication: [(publication: String, items: [IndexedArticle])] = []
        var flatIndexed: [IndexedArticle] = []
        var counter = 1

        for group in grouped {
            var groupItems: [IndexedArticle] = []
            for article in group.articles {
                let itemID = String(format: "article-%03d", counter)
                let href = String(format: "articles/article-%03d.xhtml", counter)
                let indexed = IndexedArticle(itemID: itemID, href: href, article: article)
                groupItems.append(indexed)
                flatIndexed.append(indexed)
                entries.append(ZipEntry(
                    path: "OEBPS/\(href)",
                    data: Data(articleXHTML(article).utf8)
                ))
                counter += 1
            }
            indexedByPublication.append((publication: group.publication, items: groupItems))
        }

        // 5b. Embedded article images (OEBPS/images/...)
        for image in resolvedImages {
            let isTextBased = image.mediaType == "image/svg+xml"
            entries.append(ZipEntry(
                path: "OEBPS/\(image.href)",
                data: image.data,
                compress: isTextBased
            ))
        }

        // 6. OEBPS/nav.xhtml (EPUB 3 grouped ToC)
        let navContent = buildNavXHTML(
            title: input.title,
            groups: indexedByPublication.map { ($0.publication, $0.items.map { ($0.href, $0.article) }) }
        )
        entries.append(ZipEntry(
            path: "OEBPS/nav.xhtml",
            data: Data(navContent.utf8)
        ))

        // 7. OEBPS/toc.ncx (EPUB 2 grouped ToC)
        let ncxContent = buildTOCNCX(
            title: input.title,
            bookID: input.bookID,
            groups: indexedByPublication.map { ($0.publication, $0.items.map { ($0.href, $0.article) }) }
        )
        entries.append(ZipEntry(
            path: "OEBPS/toc.ncx",
            data: Data(ncxContent.utf8)
        ))

        // 8. OEBPS/content.opf
        let opfContent = buildContentOPF(
            title: input.title,
            bookID: input.bookID,
            createdAt: input.createdAt,
            articleManifestItems: flatIndexed.map { ($0.itemID, $0.href) },
            imageManifestItems: resolvedImages
        )
        entries.append(ZipEntry(
            path: "OEBPS/content.opf",
            data: Data(opfContent.utf8)
        ))

        return try ZipArchiveBuilder.build(entries: entries)
    }

    private static func groupByPublication(_ articles: [NewsletterArticle]) -> [(publication: String, articles: [NewsletterArticle])] {
        var dict: [String: [NewsletterArticle]] = [:]
        for article in articles {
            let pub = article.publication.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = pub.isEmpty ? "Newsletter" : pub
            dict[key, default: []].append(article)
        }
        return dict.keys
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { key in
                let sortedArticles = (dict[key] ?? []).sorted { $0.date > $1.date }
                return (publication: key, articles: sortedArticles)
            }
    }

    private static let containerXML = """
    <?xml version="1.0" encoding="UTF-8"?>
    <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
      <rootfiles>
        <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
      </rootfiles>
    </container>
    """

    private static let eInkCSS = """
    @page {
      margin: 1.5em 1.2em;
    }
    body {
      font-family: "Bookerly", "Georgia", "Palatino", serif;
      font-size: 1em;
      line-height: 1.58;
      color: #000000;
      background-color: #ffffff;
      margin: 0;
      padding: 0;
      text-rendering: optimizeLegibility;
    }
    h1, h2, h3, h4, h5, h6 {
      font-family: "Bookerly", "Georgia", serif;
      font-weight: bold;
      line-height: 1.25;
      color: #000000;
      page-break-after: avoid;
      break-after: avoid;
      margin-top: 1.3em;
      margin-bottom: 0.45em;
    }
    h1 { font-size: 1.65em; margin-top: 0.2em; }
    h2 { font-size: 1.32em; }
    h3 { font-size: 1.12em; }
    p {
      margin: 0 0 0.85em 0;
      text-align: justify;
      orphans: 2;
      widows: 2;
    }
    .article-header {
      border-bottom: 2px solid #222222;
      padding-bottom: 0.8em;
      margin-bottom: 1.25em;
    }
    .publication-kicker {
      font-size: 0.82em;
      text-transform: uppercase;
      letter-spacing: 0.08em;
      color: #333333;
      margin-bottom: 0.35em;
    }
    .article-meta {
      font-size: 0.88em;
      font-style: italic;
      color: #444444;
      margin-top: 0.3em;
    }
    blockquote {
      margin: 1em 0 1em 0.6em;
      padding: 0.2em 0 0.2em 0.9em;
      border-left: 3px solid #333333;
      color: #111111;
      font-style: italic;
    }
    pre, code {
      font-family: monospace;
      font-size: 0.88em;
      background-color: #f4f4f4;
    }
    pre {
      padding: 0.7em;
      border: 1px solid #cccccc;
      white-space: pre-wrap;
      word-wrap: break-word;
    }
    img {
      max-width: 100%;
      height: auto;
      display: block;
      margin: 1em auto;
    }
    a {
      color: #000000;
      text-decoration: underline;
    }
    hr {
      border: none;
      border-top: 1px solid #888888;
      margin: 1.4em 0;
    }
    ul, ol {
      margin: 0.6em 0 0.9em 1.4em;
      padding: 0;
    }
    li {
      margin-bottom: 0.35em;
    }
    nav#toc ol {
      list-style-type: none;
      margin-left: 0;
      padding-left: 0;
    }
    nav#toc li.pub-group {
      margin-top: 0.9em;
      margin-bottom: 0.5em;
    }
    nav#toc li.pub-group > span.pub-title {
      font-weight: bold;
      font-size: 1.08em;
      display: block;
      border-bottom: 1px solid #cccccc;
      padding-bottom: 0.2em;
      margin-bottom: 0.35em;
    }
    nav#toc li.pub-group ol {
      margin-left: 1em;
    }
    nav#toc li.article-item {
      margin-bottom: 0.35em;
    }
    .cover-page {
      text-align: center;
      margin: 0;
      padding: 0;
    }
    .cover-page img {
      max-width: 100%;
      max-height: 100%;
      margin: 0 auto;
    }
    """

    private static func coverXHTML(title: String) -> String {
        let escapedTitle = HTMLCleaner.escapeXMLText(title)
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xml:lang="en" lang="en">
        <head>
          <meta charset="UTF-8"/>
          <title>\(escapedTitle)</title>
          <link rel="stylesheet" type="text/css" href="styles/epub.css"/>
        </head>
        <body class="cover-page">
          <div>
            <img src="cover.jpg" alt="\(HTMLCleaner.escapeXMLAttribute(title))"/>
          </div>
        </body>
        </html>
        """
    }

    private static func articleXHTML(_ article: NewsletterArticle) -> String {
        let escapedTitle = HTMLCleaner.escapeXMLText(article.title)
        let escapedPub = HTMLCleaner.escapeXMLText(article.publication)
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateStyle = .medium
        let dateStr = HTMLCleaner.escapeXMLText(dateFormatter.string(from: article.date))

        let authorPart = article.author.isEmpty || article.author.caseInsensitiveCompare(article.publication) == .orderedSame
            ? ""
            : "By \(HTMLCleaner.escapeXMLText(article.author)) • "

        let webLinkPart: String
        if let webURL = article.webURL {
            let href = HTMLCleaner.escapeXMLAttribute(webURL.absoluteString)
            webLinkPart = " • <a href=\"\(href)\">Web version</a>"
        } else {
            webLinkPart = ""
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xml:lang="en" lang="en">
        <head>
          <meta charset="UTF-8"/>
          <title>\(escapedTitle)</title>
          <link rel="stylesheet" type="text/css" href="../styles/epub.css"/>
        </head>
        <body>
          <article>
            <header class="article-header">
              <div class="publication-kicker">\(escapedPub)</div>
              <h1>\(escapedTitle)</h1>
              <div class="article-meta">\(authorPart)\(dateStr)\(webLinkPart)</div>
            </header>
            <section class="article-body">
              \(article.cleanedXHTMLBody)
            </section>
          </article>
        </body>
        </html>
        """
    }

    private static func buildNavXHTML(
        title: String,
        groups: [(publication: String, items: [(href: String, article: NewsletterArticle)])]
    ) -> String {
        let escapedTitle = HTMLCleaner.escapeXMLText(title)
        var listItems = ""
        for group in groups {
            let pubName = HTMLCleaner.escapeXMLText(group.publication)
            var subItems = ""
            for item in group.items {
                let href = HTMLCleaner.escapeXMLAttribute(item.href)
                let artTitle = HTMLCleaner.escapeXMLText(item.article.title)
                subItems += "          <li class=\"article-item\"><a href=\"\(href)\">\(artTitle)</a></li>\n"
            }
            listItems += """
                  <li class="pub-group">
                    <span class="pub-title">\(pubName)</span>
                    <ol>
            \(subItems)        </ol>
                  </li>

            """
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="en" lang="en">
        <head>
          <meta charset="UTF-8"/>
          <title>Table of Contents — \(escapedTitle)</title>
          <link rel="stylesheet" type="text/css" href="styles/epub.css"/>
        </head>
        <body>
          <nav epub:type="toc" id="toc">
            <h1>\(escapedTitle)</h1>
            <ol>
        \(listItems)    </ol>
          </nav>
        </body>
        </html>
        """
    }

    private static func buildTOCNCX(
        title: String,
        bookID: String,
        groups: [(publication: String, items: [(href: String, article: NewsletterArticle)])]
    ) -> String {
        let escapedTitle = HTMLCleaner.escapeXMLText(title)
        let escapedID = HTMLCleaner.escapeXMLAttribute(bookID)
        var playOrder = 1
        var navPoints = ""

        for group in groups {
            guard let firstHref = group.items.first?.href else { continue }
            let pubName = HTMLCleaner.escapeXMLText(group.publication)
            let groupOrder = playOrder
            playOrder += 1

            var children = ""
            for item in group.items {
                let artOrder = playOrder
                playOrder += 1
                let artTitle = HTMLCleaner.escapeXMLText(item.article.title)
                let href = HTMLCleaner.escapeXMLAttribute(item.href)
                children += """
                      <navPoint id="navPoint-\(artOrder)" playOrder="\(artOrder)">
                        <navLabel><text>\(artTitle)</text></navLabel>
                        <content src="\(href)"/>
                      </navPoint>

                """
            }

            navPoints += """
                <navPoint id="navPoint-\(groupOrder)" playOrder="\(groupOrder)">
                  <navLabel><text>\(pubName)</text></navLabel>
                  <content src="\(HTMLCleaner.escapeXMLAttribute(firstHref))"/>
            \(children)    </navPoint>

            """
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
          <head>
            <meta name="dtb:uid" content="\(escapedID)"/>
            <meta name="dtb:depth" content="2"/>
            <meta name="dtb:totalPageCount" content="0"/>
            <meta name="dtb:maxPageNumber" content="0"/>
          </head>
          <docTitle><text>\(escapedTitle)</text></docTitle>
          <navMap>
        \(navPoints)  </navMap>
        </ncx>
        """
    }

    private static func buildContentOPF(
        title: String,
        bookID: String,
        createdAt: Date,
        articleManifestItems: [(id: String, href: String)],
        imageManifestItems: [BundledEPUBImage]
    ) -> String {
        let escapedTitle = HTMLCleaner.escapeXMLText(title)
        let escapedID = HTMLCleaner.escapeXMLText(bookID)
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        let modifiedTimestamp = isoFormatter.string(from: createdAt)

        var manifestEntries = """
            <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
            <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            <item id="css" href="styles/epub.css" media-type="text/css"/>
            <item id="cover-image" href="cover.jpg" media-type="image/jpeg" properties="cover-image"/>
            <item id="cover-page" href="cover.xhtml" media-type="application/xhtml+xml"/>

        """

        var spineEntries = """
            <itemref idref="cover-page"/>
            <itemref idref="nav"/>

        """

        for item in articleManifestItems {
            manifestEntries += "    <item id=\"\(item.id)\" href=\"\(item.href)\" media-type=\"application/xhtml+xml\"/>\n"
            spineEntries += "    <itemref idref=\"\(item.id)\"/>\n"
        }

        for img in imageManifestItems {
            manifestEntries += "    <item id=\"\(img.id)\" href=\"\(img.href)\" media-type=\"\(img.mediaType)\"/>\n"
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="bookid">urn:uuid:\(escapedID)</dc:identifier>
            <dc:title>\(escapedTitle)</dc:title>
            <dc:language>en</dc:language>
            <dc:creator>Newsletters to Kindle</dc:creator>
            <meta property="dcterms:modified">\(modifiedTimestamp)</meta>
            <meta name="cover" content="cover-image"/>
          </metadata>
          <manifest>
        \(manifestEntries)  </manifest>
          <spine toc="ncx">
        \(spineEntries)  </spine>
        </package>
        """
    }
}
