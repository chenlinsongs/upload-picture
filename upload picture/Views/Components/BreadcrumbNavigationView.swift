import SwiftUI

struct BreadcrumbNavigationView: View {
    let breadcrumbs: [Breadcrumb]
    let onTapCrumb: (Breadcrumb) -> Void
    
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(breadcrumbs) { crumb in
                    HStack(spacing: 4) {
                        Button {
                            onTapCrumb(crumb)
                        } label: {
                            Text(crumb.name)
                                .font(.subheadline)
                                .foregroundColor(crumb.isRoot ? .blue : .primary)
                                .fontWeight(crumb.isRoot ? .semibold : .regular)
                        }
                        
                        if crumb.id != breadcrumbs.last?.id {
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .padding([.leading, .trailing], 8)
        }
        .frame(height: 30)
    }
}

