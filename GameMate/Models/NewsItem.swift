import Foundation

struct NewsItem: Identifiable, Hashable, Codable {
    let id: String
    let title: String
    let summary: String
    let link: URL?
    let source: String
    let publishedAt: Date?
    let imageURL: URL?

    init(
        title: String,
        summary: String,
        link: URL?,
        source: String,
        publishedAt: Date?,
        imageURL: URL?
    ) {
        self.title = title
        self.summary = summary
        self.link = link
        self.source = source
        self.publishedAt = publishedAt
        self.imageURL = imageURL
        let key = link?.absoluteString ?? title
        self.id = "\(source)|\(key)"
    }
}