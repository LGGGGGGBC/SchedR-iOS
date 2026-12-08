import SwiftUI

/// 「校园」页：教务与生活服务的第二屏入口
struct CampusView: View {
    var body: some View {
        NavigationView {
            List {
                Section {
                    NavigationLink(destination: ScoresView()) {
                        entry(name: "成绩查询", detail: "全部已出成绩，按学期分组",
                              icon: "chart.bar.doc.horizontal", color: Theme.palette[0])
                    }
                    NavigationLink(destination: ExamsView()) {
                        entry(name: "考试安排", detail: "考试时间、考场与座位号",
                              icon: "calendar.badge.clock", color: Theme.palette[1])
                    }
                    NavigationLink(destination: FreeClassroomView()) {
                        entry(name: "空闲教室", detail: "按校区、日期和节次查空教室",
                              icon: "door.left.hand.open", color: Theme.palette[2])
                    }
                } header: {
                    Text("教务")
                }

                Section {
                    NavigationLink(destination: HomeworkView()) {
                        entry(name: "学习通作业", detail: "未交作业、截止时间与所属课程",
                              icon: "doc.text.fill", color: Theme.palette[3])
                    }
                    NavigationLink(destination: SeatView()) {
                        entry(name: "座位预约", detail: "图书馆座位：查空位、选座、提交",
                              icon: "chair.lounge.fill", color: Theme.palette[5])
                    }
                } header: {
                    Text("学习通")
                }

                Section {
                    NavigationLink(destination: PddView()) {
                        entry(name: "拼多多快递", detail: "快递助手 + 多多驿站包裹与取件码",
                              icon: "bag.fill", color: Theme.palette[0])
                    }
                    NavigationLink(destination: CainiaoView()) {
                        entry(name: "菜鸟驿站", detail: "圆通妈妈驿站包裹与取件码",
                              icon: "shippingbox.fill", color: Theme.palette[3])
                    }
                    NavigationLink(destination: UJingView()) {
                        entry(name: "U净洗衣", detail: "洗衣房空闲、套餐与下单",
                              icon: "tshirt.fill", color: Theme.palette[1])
                    }
                    NavigationLink(destination: PowerView()) {
                        entry(name: "宿舍电费", detail: "慧新E校照明电费余额",
                              icon: "bolt.fill", color: Theme.palette[4])
                    }
                } header: {
                    Text("生活")
                }

                Section {
                } footer: {
                    Text("数据全部直连学校系统，不在任何第三方服务器上中转。")
                }
            }
            .navigationTitle("校园")
        }
        .navigationViewStyle(.stack)
    }

    private func entry(name: String, detail: String, icon: String, color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.body.weight(.medium))
                Text(detail).font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
