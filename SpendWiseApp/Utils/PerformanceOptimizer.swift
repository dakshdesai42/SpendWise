import SwiftUI
import Combine

// MARK: - Image Cache (for category icons rendered as images)

final class ImageCache {
    static let shared = ImageCache()
    private let cache = NSCache<NSString, UIImage>()

    init() {
        cache.countLimit = 100
        cache.totalCostLimit = 50 * 1024 * 1024 // 50MB
    }

    func image(forKey key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func setImage(_ image: UIImage, forKey key: String) {
        cache.setObject(image, forKey: key as NSString)
    }
}

// MARK: - Debouncer for Search/Filter

final class Debouncer: ObservableObject {
    @Published var debouncedValue = ""
    @Published var value = "" {
        didSet {
            cancellable?.cancel()
            cancellable = Just(value)
                .delay(for: .milliseconds(delay), scheduler: RunLoop.main)
                .sink { [weak self] in
                    self?.debouncedValue = $0
                }
        }
    }

    private var cancellable: AnyCancellable?
    private let delay: Int

    init(delay: Int = 300) {
        self.delay = delay
    }
}

// MARK: - Lazy Data Loader

@MainActor
final class LazyDataLoader<T>: ObservableObject {
    @Published var data: T?
    @Published var isLoading = false
    @Published var error: Error?

    private var hasLoaded = false

    func loadIfNeeded(_ loader: @escaping () async throws -> T) async {
        guard !hasLoaded && !isLoading else { return }
        isLoading = true
        do {
            data = try await loader()
            hasLoaded = true
        } catch {
            self.error = error
        }
        isLoading = false
    }

    func invalidate() {
        hasLoaded = false
        data = nil
    }
}

// MARK: - Prefetch Manager

@MainActor
final class PrefetchManager: ObservableObject {
    private var prefetchedMonths: Set<String> = []
    private let expenseService = ExpenseService()

    func prefetchAdjacentMonths(userId: String, currentMonth: String) {
        let months = DateHelpers.previousMonthKeys(count: 3)
        for month in months where !prefetchedMonths.contains(month) {
            prefetchedMonths.insert(month)
            Task.detached(priority: .background) { [expenseService] in
                _ = try? await expenseService.getExpensesByMonth(userId: userId, month: month)
            }
        }
    }
}

// MARK: - Skeleton Loading View

struct SkeletonRow: View {
    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.surfaceTertiary)
                .frame(width: 48, height: 48)
                .shimmer()

            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.surfaceTertiary)
                    .frame(width: 140, height: 14)
                    .shimmer()
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.surfaceTertiary)
                    .frame(width: 80, height: 10)
                    .shimmer()
            }

            Spacer()

            RoundedRectangle(cornerRadius: 4)
                .fill(Color.surfaceTertiary)
                .frame(width: 70, height: 16)
                .shimmer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
    }
}

struct SkeletonCardList: View {
    var count: Int = 5

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { _ in
                SkeletonRow()
                Divider().background(Color.borderSubtle)
            }
        }
    }
}

// MARK: - Throttled Scroll Handler

struct ScrollOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct ScrollOffsetModifier: ViewModifier {
    let coordinateSpace: String
    let onChange: (CGFloat) -> Void

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { geo in
                    Color.clear.preference(
                        key: ScrollOffsetPreferenceKey.self,
                        value: geo.frame(in: .named(coordinateSpace)).minY
                    )
                }
            )
            .onPreferenceChange(ScrollOffsetPreferenceKey.self) { value in
                onChange(value)
            }
    }
}

extension View {
    func onScrollOffset(in coordinateSpace: String, onChange: @escaping (CGFloat) -> Void) -> some View {
        modifier(ScrollOffsetModifier(coordinateSpace: coordinateSpace, onChange: onChange))
    }
}

// MARK: - Memory Pressure Observer

final class MemoryPressureObserver: ObservableObject {
    @Published var isLowMemory = false

    init() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMemoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil
        )
    }

    @objc private func handleMemoryWarning() {
        DispatchQueue.main.async {
            self.isLowMemory = true
            ImageCache.shared.image(forKey: "") // Trigger cache trim
        }
    }
}
