import SwiftUI
import PhotosUI

struct MeView: View {
    @EnvironmentObject var state: AppState
    @State private var showEditProfile = false
    @State private var pickerItem: PhotosPickerItem?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // 资料卡
                VStack(spacing: 10) {
                    AvatarView(url: state.me.avatar, size: 72, placeholder: "🐱")
                    Text(state.me.nickname.isEmpty ? "声域用户" : state.me.nickname)
                        .font(.system(size: 19, weight: .semibold)).foregroundColor(C.text)
                    Text("账号：\(state.me.username)").font(.system(size: 12)).foregroundColor(C.sub)

                    HStack(spacing: 10) {
                        Button { showEditProfile = true } label: {
                            Label("编辑资料", systemImage: "square.and.pencil")
                                .font(.system(size: 13)).foregroundColor(C.green)
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .background(C.green.opacity(0.12)).cornerRadius(8)
                        }
                        PhotosPicker(selection: $pickerItem, matching: .images) {
                            Label("换头像", systemImage: "photo")
                                .font(.system(size: 13)).foregroundColor(C.blue)
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .background(C.blue.opacity(0.12)).cornerRadius(8)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .background(C.bgCard)
                .cornerRadius(16)
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(C.stroke, lineWidth: 1))
                .onChange(of: pickerItem) { _, new in
                    guard let new = new else { return }
                    new.loadTransferable(type: Data.self) { result in
                        if case .success(let data?) = result, let img = UIImage(data: data) {
                            let scaled = resizeImage(img, max: 400)
                            let base64 = scaled.jpegData(compressionQuality: 0.8)?.base64EncodedString() ?? ""
                            state.uploadAvatar("data:image/jpeg;base64," + base64)
                        }
                    }
                }

                // 房间号
                HStack {
                    Image(systemName: "number.circle.fill").foregroundColor(C.green)
                    Text("我的房间号").foregroundColor(C.text)
                    Spacer()
                    Text(state.myRoomCode.isEmpty ? "未分配" : state.myRoomCode)
                        .foregroundColor(C.sub)
                }
                .padding(14).background(C.bgCard).cornerRadius(12)

                // 设置
                Button { state.showSettings = true } label: {
                    HStack {
                        Image(systemName: "gearshape.fill").foregroundColor(C.purple)
                        Text("服务器与访问码").foregroundColor(C.text)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundColor(C.sub)
                    }
                    .padding(14).background(C.bgCard).cornerRadius(12)
                }

                // 退出登录
                Button { state.logout() } label: {
                    Text("退出登录").font(.system(size: 15, weight: .medium))
                        .foregroundColor(C.red).frame(maxWidth: .infinity).frame(height: 46)
                        .background(C.red.opacity(0.1)).cornerRadius(12)
                }
                .padding(.top, 20)
            }
            .padding(16)
        }
        .scrollContentBackground(.hidden)
        .sheet(isPresented: $showEditProfile) { EditProfileSheet() }
    }

    private func resizeImage(_ img: UIImage, max: CGFloat) -> UIImage {
        let ratio = min(max/img.size.width, max/img.size.height, 1)
        let size = CGSize(width: img.size.width*ratio, height: img.size.height*ratio)
        UIGraphicsBeginImageContext(size)
        img.draw(in: CGRect(origin: .zero, size: size))
        let out = UIGraphicsGetImageFromCurrentImageContext() ?? img
        UIGraphicsEndImageContext()
        return out
    }
}
