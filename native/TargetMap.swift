import SwiftUI

struct TargetMap: View {
    @Binding var profile: Profile
    let index: Int

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                LinearGradient(colors: [Color(red: 0.08, green: 0.12, blue: 0.2), Color(red: 0.02, green: 0.22, blue: 0.24)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Canvas { context, size in
                    for step in 1..<8 {
                        let fraction = CGFloat(step) / 8
                        var lines = Path()
                        lines.move(to: CGPoint(x: 0, y: size.height * fraction))
                        lines.addLine(to: CGPoint(x: size.width, y: size.height * fraction))
                        lines.move(to: CGPoint(x: size.width * fraction, y: 0))
                        lines.addLine(to: CGPoint(x: size.width * fraction, y: size.height))
                        context.stroke(lines, with: .color(.white.opacity(0.13)), lineWidth: 1)
                    }
                }
                ForEach(profile.targets.indices, id: \.self) { i in
                    let t = profile.targets[i]
                    Text(Profile.symbols[i]).font(.headline)
                        .frame(width: 34, height: 34)
                        .background(i == index ? Color.mint : Color.white.opacity(0.15), in: .circle)
                        .foregroundStyle(i == index ? .black : .white)
                        .overlay { Circle().stroke(.white, lineWidth: i == index ? 2 : 0.5) }
                        .position(x: size.width * t.x, y: size.height * t.y).zIndex(i == index ? 1 : 0)
                }
            }
            .clipShape(.rect(cornerRadius: 16))
            .contentShape(.rect)
            .onTapGesture { point in
                profile.targets[index] = .init(x: min(0.99, max(0.01, point.x/size.width)),
                                               y: min(0.99, max(0.01, point.y/size.height)))
            }
            .accessibilityHidden(true)
        }
    }
}
