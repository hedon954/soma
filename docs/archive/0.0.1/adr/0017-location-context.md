# ADR 0017：位置作为受控的 Turn 上下文

- 状态：已采纳
- 日期：2026-07-30
- 关联：[ADR 0001](0001-local-first-dual-data-spaces.md)

## 背景

位置能补充个人足迹，并在用户忘记切换健身房时提供更准确的场馆上下文。精确位置属于敏感数据，不能被当作常驻 Agent 工具。

## 决策

- 位置默认关闭，由用户从聊天或隐私设置主动开启。
- 只申请前台 `When In Use` 权限，并在每次发送时调用一次性定位。
- 不启用后台定位、持续更新、地理围栏或“始终允许”权限。
- 定位结果保存为当前数据空间内的 `LocationSnapshot`；足迹展示语义位置，原始坐标不进入
  远程请求。
- 地址解析在 iOS 26 及以上使用 MapKit reverse geocoding，旧系统使用 Core Location
  兼容路径；解析失败时仍保留坐标和精度事实。
- 健身房可以由用户明确绑定当前位置。唯一空间命中只影响本次 Turn 的 `effectiveGymID`，
  不改变 `GymProfile.isCurrent`。

## 数据流

```text
用户开启位置
  → 发送时 requestLocation
  → 本地 LocationSnapshot
      ├─ 足迹语义位置
      └─ 本地确定性健身房匹配
```

远程模型最多接收语义位置和本次健身房；不接收经纬度或水平精度。

## 未选择的方案

- App 启动时申请定位：缺少当下用途，干扰且难以建立信任。
- 持续或后台跟踪：超出个人足迹所需的最小权限。
- 根据位置静默切换全局健身房：室内精度和同楼场馆会造成错误状态。
- 把位置暴露成模型可任意调用的 Tool：扩大权限与远程数据边界。

## 结果

- 位置是可选、一次性、可删除的用户事实。
- 场馆判断是本地确定性能力，Agent 只消费结果。

## 参考

- [Apple：Requesting authorization to use location services](https://developer.apple.com/documentation/corelocation/requesting-authorization-to-use-location-services)
- [Apple：CLLocationManager.requestLocation](https://developer.apple.com/documentation/corelocation/cllocationmanager/requestlocation())
- [Apple：MKReverseGeocodingRequest](https://developer.apple.com/documentation/mapkit/mkreversegeocodingrequest)
