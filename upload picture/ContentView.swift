//
//  ContentView.swift
//  upload picture
//
//  Created by linsong.chen on 2025/10/19.
//

import SwiftUI
import PhotosUI // 步骤 2.1: 导入 PhotosUI 框架

struct ContentView: View {
    // 步骤 2.2: 使用 @State 变量来存储用户选择的照片
    @State private var selectedPhotoItem: PhotosPickerItem?
    // 步骤 2.3: 使用 @State 变量来存储加载后的图片
    @State private var selectedImage: Image?

    var body: some View {
        VStack {
            // 步骤 2.4: 显示选中的照片，如果没有则显示一个占位符
            if let selectedImage = selectedImage {
                selectedImage
                    .resizable()
                    .scaledToFit()
                    .frame(width: 600, height: 600)
            } else {
                Image(systemName: "photo.on.rectangle.angled")
                    .imageScale(.large)
                    .foregroundStyle(.tint)
                Text("选择一张照片")
            }

            // 步骤 2.5: 添加 PhotosPicker 按钮，用于触发照片选择器
            PhotosPicker("选择照片", selection: $selectedPhotoItem, matching: .images)
                .padding(.top)
        }
        .padding()
        // 步骤 2.6: 当 selectedPhotoItem 发生变化时，异步加载图片
        .onChange(of: selectedPhotoItem) {
            Task {
                if let loadedImage = try? await selectedPhotoItem?.loadTransferable(type: Image.self) {
                    selectedImage = loadedImage
                } else {
                    print("加载失败")
                }
            }
        }
    }
}

#Preview {
    ContentView()
}
