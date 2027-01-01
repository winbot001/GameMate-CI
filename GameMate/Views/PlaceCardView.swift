import SwiftUI
import MapKit

/// 聊天里的地点卡片：地图预览 + 地点信息 + 一键打开系统地图
struct PlaceCardView: View {
    let places: [ChatPlace]

    @Environment(\.openURL) private var openURL

    private var primary: ChatPlace? { places.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            map
            if places.count > 1 {
                list
            } else if let place = primary, let address = place.address {
                addressRow(place, address)
            }
            button
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "mappin.circle.fill")
                .font(.gmIcon(15))
                .foregroundStyle(Theme.accentText)
            Text(places.count > 1 ? "已标记 \(places.count) 个地点" : "已定位")
                .font(.gmCardTitle)
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 0)
            if let place = primary, let distance = place.distanceText {
                Text(distance)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
    }

    // MARK: - 地图

    private var map: some View {
        Map(initialPosition: .region(region), interactionModes: []) {
            ForEach(places.prefix(6)) { place in
                Marker(place.name, coordinate: place.coordinate)
                    .tint(Theme.accent)
            }
        }
        .frame(height: 168)
        .overlay(alignment: .bottomTrailing) {
            Text("地图")
                .font(.gmMeta)
                .foregroundStyle(Theme.secondaryText)
                .padding(4)
        }
        .contentShape(Rectangle())
        .onTapGesture { openPrimary() }
    }

    private var region: MKCoordinateRegion {
        guard let first = primary else {
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 31.23, longitude: 121.47),
                span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
            )
        }

        let latitudes = places.map(\.latitude)
        let longitudes = places.map(\.longitude)
        let minLat = latitudes.min() ?? first.latitude
        let maxLat = latitudes.max() ?? first.latitude
        let minLon = longitudes.min() ?? first.longitude
        let maxLon = longitudes.max() ?? first.longitude

        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2,
            longitude: (minLon + maxLon) / 2
        )
        let span = MKCoordinateSpan(
            latitudeDelta: max((maxLat - minLat) * 1.6, 0.004),
            longitudeDelta: max((maxLon - minLon) * 1.6, 0.004)
        )
        return MKCoordinateRegion(center: center, span: span)
    }

    // MARK: - 列表

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(places.prefix(4).enumerated()), id: \.element.id) { index, place in
                Button {
                    openURL(place.mapsURL ?? URL(string: "https://maps.apple.com/")!)
                } label: {
                    HStack(spacing: Space.s) {
                        Image(systemName: "mappin")
                            .font(.gmIcon(12))
                            .foregroundStyle(Theme.accentText)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(place.name)
                                .font(.gmBody.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            if let address = place.address {
                                Text(address)
                                    .font(.gmMeta)
                                    .foregroundStyle(Theme.tertiaryText)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: Space.s)
                        if let distance = place.distanceText {
                            Text(distance.replacingOccurrences(of: "距你 ", with: ""))
                                .font(.gmMeta)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, Space.s)
                }
                .buttonStyle(.plain)

                if index < min(places.count, 4) - 1 {
                    Rectangle()
                        .fill(Theme.stroke.opacity(0.4))
                        .frame(height: 1)
                        .padding(.leading, Space.m + 18)
                }
            }
        }
    }

    private func addressRow(_ place: ChatPlace, _ address: String) -> some View {
        HStack(spacing: Space.s) {
            Image(systemName: "mappin")
                .font(.gmIcon(12))
                .foregroundStyle(Theme.accentText)
            VStack(alignment: .leading, spacing: 1) {
                Text(place.name)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(address)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
    }

    private var button: some View {
        Button {
            openPrimary()
        } label: {
            HStack(spacing: Space.s) {
                Image(systemName: "location.north.line.fill")
                    .font(.gmIcon(13))
                Text("在系统地图中查看")
                    .font(.gmMeta.weight(.medium))
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.gmIcon(11, weight: .semibold))
            }
            .foregroundStyle(Theme.accentText)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s + 2)
            .background(Theme.accentSoft)
        }
        .buttonStyle(.plain)
    }

    private func openPrimary() {
        guard let url = primary?.mapsURL else { return }
        openURL(url)
    }
}
