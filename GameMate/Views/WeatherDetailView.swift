import SwiftUI

struct WeatherDetailView: View {
    let snapshot: WeatherSnapshot
    let placeName: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    hero
                    hourlySection
                    dailySection
                    Text("数据来自 Open-Meteo，仅供参考")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .background(AppBackground())
            .navigationTitle(placeName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    // MARK: - 当前

    private var hero: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .top, spacing: Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Int(snapshot.current.temperature.rounded()))°")
                        .scaledHeroText()
                        .foregroundStyle(Theme.textPrimary)
                    Text(WeatherCode.describe(snapshot.current.code))
                        .font(.gmTitle)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 0)
                Image(systemName: WeatherCode.symbol(snapshot.current.code, isDay: snapshot.current.isDay))
                    .font(.gmIcon(46))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(WeatherCode.tint(snapshot.current.code))
            }

            if let today = snapshot.daily.first {
                Text("今天 \(Int(today.low.rounded()))° ~ \(Int(today.high.rounded()))°")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
            }

            Rectangle()
                .fill(Theme.stroke.opacity(0.5))
                .frame(height: 1)

            HStack(spacing: Space.m) {
                metric("体感", "\(Int(snapshot.current.apparent.rounded()))°")
                metric("湿度", "\(Int(snapshot.current.humidity.rounded()))%")
                if let direction = snapshot.current.windDirection {
                    metric("风", "\(WindScale.direction(direction)) \(WindScale.force(snapshot.current.wind)) 级")
                } else {
                    metric("风速", "\(Int(snapshot.current.wind.rounded())) km/h")
                }
                if let air = snapshot.airQuality {
                    metric("空气", "\(air.aqi) \(air.shortLevel)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
            Text(value)
                .font(.gmBody.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 逐小时

    @ViewBuilder
    private var hourlySection: some View {
        if !snapshot.hourly.isEmpty {
            SectionBox("未来 24 小时") {
                ScrollView(.horizontal) {
                    HStack(spacing: Space.m) {
                        ForEach(Array(snapshot.hourly.prefix(24))) { hour in
                            VStack(spacing: 6) {
                                Text(Format.hourLabel(hour.time))
                                    .font(.gmMeta)
                                    .foregroundStyle(Theme.secondaryText)
                                Image(systemName: WeatherCode.symbol(hour.code, isDay: true))
                                    .font(.gmIcon(17))
                                    .symbolRenderingMode(.hierarchical)
                                    .foregroundStyle(WeatherCode.tint(hour.code))
                                Text("\(Int(hour.temperature.rounded()))°")
                                    .font(.gmBody.weight(.medium))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(hour.precipitation > 0 ? "\(Int(hour.precipitation))%" : " ")
                                    .font(.gmMeta)
                                    .foregroundStyle(Theme.accentText)
                            }
                            .frame(width: 46)
                        }
                    }
                    .padding(.vertical, Space.s)
                }
                .scrollIndicators(.hidden)
                .card(padding: Space.m)
            }
        }
    }

    // MARK: - 未来几天

    @ViewBuilder
    private var dailySection: some View {
        if !snapshot.daily.isEmpty {
            SectionBox("未来几天") {
                GroupCard {
                    let days = snapshot.daily
                    ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                        GroupRow(showDivider: index < days.count - 1) {
                            HStack(spacing: Space.m) {
                                Text(Format.weekdayLabel(day.day))
                                    .font(.gmBody)
                                    .foregroundStyle(Theme.textPrimary)
                                    .frame(width: 40, alignment: .leading)
                                Image(systemName: WeatherCode.symbol(day.code, isDay: true))
                                    .font(.gmIcon(15))
                                    .symbolRenderingMode(.hierarchical)
                                    .foregroundStyle(WeatherCode.tint(day.code))
                                if day.precipitation > 0 {
                                    Text("\(Int(day.precipitation))%")
                                        .font(.gmMeta)
                                        .foregroundStyle(Theme.accentText)
                                }
                                Spacer(minLength: Space.s)
                                Text("\(Int(day.low.rounded()))° ~ \(Int(day.high.rounded()))°")
                                    .font(.gmBody.weight(.medium))
                                    .foregroundStyle(Theme.textPrimary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
    }
}
