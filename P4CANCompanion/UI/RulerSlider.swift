import SwiftUI

/// 横向刻度尺（参考时钟/闹钟的时间调节）：拖动中间刻度过数，按步进吸附，带触感反馈。
///
/// iOS 16 版本：系统在 iOS 17 才提供 `scrollTargetBehavior` / `scrollPosition` /
/// `contentMargins`，这里改用 `DragGesture` + 偏移量自行实现跟手滚动与吸附，
/// 保留同样的视觉与手感（1:1 跟手、边缘轻微回弹、松手吸附、吸附时一次触感）。
struct RulerSlider: View {
    let title: String
    let unit: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    /// 每隔多少步显示一个数字刻度（其余只画短线）。
    var majorEvery: Int = 5
    /// 副标题（例如换算公式），可选。
    var caption: String? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 连续刻度位置（0 = 左端第一个刻度），拖动时可为小数。
    @State private var liveIndex: Double = 0
    /// 拖动起点位置；nil 表示当前不在拖动中。
    @State private var dragBase: Double?
    /// 上一次触发触感的整数刻度。
    @State private var lastTick: Int = 0

    /// 刻度间距随动态字体放大：辅助功能字号下数字会变宽，
    /// 维持 14pt 会让「50 / 100 / 150」挤成一串。
    private var tickWidth: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 26 : (dynamicTypeSize >= .xxLarge ? 18 : 14)
    }

    private var rulerHeight: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 72 : 56
    }

    private var values: [Int] {
        Array(stride(from: range.lowerBound, through: range.upperBound, by: step))
    }

    private var clampedValue: Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// 用户可感知的吸附动画：临界阻尼弹簧，不过冲（不是 momentum 交互，不该弹）。
    private var snapAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 1.0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            ruler
            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text("\(clampedValue) \(unit)"))
        .accessibilityHint(Text(L10n.t("上下轻扫调整数值", "Swipe up or down to adjust")))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                setValue(clampedValue + step, animated: true)
            case .decrement:
                setValue(clampedValue - step, animated: true)
            @unknown default:
                break
            }
        }
        .onAppear { syncFromValue(animated: false) }
        .onChange(of: value) { newValue in
            // 拖动期间由手势驱动，这里只响应外部（设备回读 / 撤销）改变。
            guard dragBase == nil else { return }
            withAnimation(snapAnimation) {
                liveIndex = index(for: newValue)
            }
            lastTick = Int(liveIndex.rounded())
        }
        .p4Feedback(.selection, trigger: clampedValue)
    }

    // MARK: - 数值标题

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .layoutPriority(1)
            Spacer(minLength: 8)
            Text("\(clampedValue)")
                // 大字号数字收紧字距（Apple 的排版规则：字号越大越紧）。
                .font(.system(.title2, design: .rounded).weight(.semibold))
                .tracking(-0.4)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentTransition(.numericText(value: Double(clampedValue)))
            Text(unit)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityHidden(true)
    }

    // MARK: - 刻度尺

    private var ruler: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            HStack(spacing: 0) {
                ForEach(values, id: \.self) { item in
                    tick(item)
                }
            }
            .frame(width: CGFloat(values.count) * tickWidth, alignment: .leading)
            .offset(x: width / 2 - tickWidth / 2 - CGFloat(liveIndex) * tickWidth)
            .frame(width: width, height: rulerHeight, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(dragGesture)
            // 边缘渐隐：提示还能继续拖，代替给整块加盒子。
            .mask(edgeFade)
            .overlay(alignment: .center) { centerMarker }
        }
        .frame(height: rulerHeight)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                if dragBase == nil { dragBase = liveIndex }
                let base = dragBase ?? liveIndex
                var next = base - Double(gesture.translation.width) / Double(tickWidth)
                // 边缘留一点点橡皮筋余量，松手后归位。
                let maxIndex = Double(values.count - 1)
                next = min(max(next, -0.6), maxIndex + 0.6)
                liveIndex = next
                let snapped = Int(next.rounded())
                if snapped != lastTick {
                    lastTick = snapped
                    commit(snapped)
                }
            }
            .onEnded { _ in
                dragBase = nil
                let maxIndex = values.count - 1
                let snapped = min(max(Int(liveIndex.rounded()), 0), maxIndex)
                withAnimation(snapAnimation) {
                    liveIndex = Double(snapped)
                }
                lastTick = snapped
                commit(snapped)
            }
    }

    /// 左右各 20pt 的渐隐，只在内容与浮层交界处出现。
    private var edgeFade: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: 20)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 20)
        }
        .allowsHitTesting(false)
    }

    private func tick(_ item: Int) -> some View {
        let index = (item - range.lowerBound) / step
        let isMajor = index % majorEvery == 0
        let isSelected = abs(liveIndex - Double(index)) < 0.5
        return VStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(isSelected ? Color.accentColor : Color.secondary.opacity(isMajor ? 0.5 : 0.25))
                .frame(width: isMajor ? 1.6 : 1, height: isMajor ? 20 : 11)
                .frame(height: 22, alignment: .bottom)
            if isMajor {
                Text("\(item)")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .fixedSize()
            }
        }
        .frame(width: tickWidth, alignment: .center)
        .contentShape(Rectangle())
        .onTapGesture {
            setValue(item, animated: true)
        }
    }

    private var centerMarker: some View {
        VStack(spacing: 0) {
            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(Color.accentColor)
                .offset(y: -1)
            Spacer(minLength: 0)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - 写入

    private func index(for rawValue: Int) -> Double {
        let clamped = min(max(rawValue, range.lowerBound), range.upperBound)
        let offset = Double(clamped - range.lowerBound) / Double(step)
        return min(max(offset, 0), Double(values.count - 1))
    }

    private func syncFromValue(animated: Bool) {
        let target = index(for: value)
        if animated {
            withAnimation(snapAnimation) { liveIndex = target }
        } else {
            liveIndex = target
        }
        lastTick = Int(target.rounded())
    }

    /// 把刻度位置换算成真实数值写回绑定。
    private func commit(_ index: Int) {
        let bounded = min(max(index, 0), values.count - 1)
        value = range.lowerBound + bounded * step
    }

    private func setValue(_ target: Int, animated: Bool) {
        let clamped = min(max(target, range.lowerBound), range.upperBound)
        let targetIndex = index(for: clamped)
        if animated {
            withAnimation(snapAnimation) { liveIndex = targetIndex }
        } else {
            liveIndex = targetIndex
        }
        lastTick = Int(targetIndex.rounded())
        value = clamped
    }
}
