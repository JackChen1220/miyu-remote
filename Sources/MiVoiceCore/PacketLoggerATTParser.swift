import Foundation

/// The two ATT server-to-client value delivery operations carried on the
/// fixed ATT L2CAP channel.
public enum ATTValueDelivery: UInt8, Equatable, Sendable {
    case notification = 0x1B
    case indication = 0x1D
}

/// One complete ATT Handle Value Notification or Indication reconstructed
/// from inbound HCI ACL packets.
///
/// `connectionHandle` is the controller's short-lived 12-bit ACL handle. It
/// is deliberately the only connection identity retained by this parser: HCI
/// addresses and PacketLogger timestamps are neither parsed nor exposed.
public struct PacketLoggerATTValue: Equatable, Sendable {
    public let connectionHandle: UInt16
    public let attributeHandle: UInt16
    public let delivery: ATTValueDelivery
    public let value: Data

    public init(
        connectionHandle: UInt16,
        attributeHandle: UInt16,
        delivery: ATTValueDelivery,
        value: Data
    ) {
        self.connectionHandle = connectionHandle & 0x0FFF
        self.attributeHandle = attributeHandle
        self.delivery = delivery
        self.value = value
    }
}

/// Payload-free counters suitable for diagnostics without retaining Bluetooth
/// addresses or unrelated packet contents.
public struct PacketLoggerATTParserStatistics: Equatable, Sendable {
    public internal(set) var xpcBlobsSeen = 0
    public internal(set) var normalizedRawACLPackets = 0
    public internal(set) var ignoredXPCBlobs = 0
    public internal(set) var recordsSeen = 0
    public internal(set) var inboundACLPacketsSeen = 0
    public internal(set) var ignoredRecords = 0
    public internal(set) var malformedRecords = 0
    public internal(set) var malformedACLPackets = 0
    public internal(set) var discardedL2CAPPDUs = 0
    public internal(set) var completedATTValues = 0

    public init() {}
}

/// Incremental, in-memory decoder for standard PacketLogger records.
///
/// PacketLogger records are framed as a big-endian 32-bit body length,
/// followed by an eight-byte timestamp, a one-byte packet type, and packet
/// bytes. Only inbound HCI ACL records (`0x03`) are inspected. The decoder
/// reassembles L2CAP fragmentation by the ephemeral ACL connection handle and
/// emits only ATT Handle Value Notifications and Indications on CID `0x0004`.
/// It does not assume any ATT attribute handle.
///
/// Input may stop anywhere, including inside the four-byte length field. Only
/// that incomplete tail and relevant in-flight ATT state are retained between
/// calls; completed and unrelated records are immediately discarded.
public struct PacketLoggerATTStreamParser: Sendable {
    private static let minimumRecordBodyLength = 9
    private static let inboundACLRecordType: UInt8 = 0x03
    private static let attCID: UInt16 = 0x0004
    private static let maximumInspectedATTPayloadLength = 512
    private static let maximumInflightPDUCount = 16
    private static let maximumInflightRecordAge = 64

    private struct InflightL2CAPPDU: Sendable {
        let expectedPayloadLength: Int
        let createdAtRecord: Int
        var receivedPayloadLength = 0
        var accumulator: ATTAccumulator

        init(expectedPayloadLength: Int, cid: UInt16, createdAtRecord: Int) {
            self.expectedPayloadLength = expectedPayloadLength
            self.createdAtRecord = createdAtRecord
            accumulator = ATTAccumulator(inspectATT: cid == PacketLoggerATTStreamParser.attCID)
        }

        var isComplete: Bool {
            receivedPayloadLength == expectedPayloadLength
        }

        mutating func append(_ bytes: ArraySlice<UInt8>) -> Bool {
            guard bytes.count <= expectedPayloadLength - receivedPayloadLength else {
                return false
            }

            receivedPayloadLength += bytes.count
            accumulator.append(bytes)
            return true
        }
    }

    /// Keeps at most the three-byte ATT operation/handle prefix until a PDU is
    /// known to be relevant. Non-ATT and non-notification payloads are counted
    /// but never copied into retained storage.
    private struct ATTAccumulator: Sendable {
        private var prefix: [UInt8] = []
        private(set) var delivery: ATTValueDelivery?
        private(set) var attributeHandle: UInt16?
        private(set) var value = Data()
        private var isDiscarding: Bool

        init(inspectATT: Bool) {
            isDiscarding = !inspectATT
        }

        mutating func append(_ bytes: ArraySlice<UInt8>) {
            guard !isDiscarding, !bytes.isEmpty else { return }

            if delivery != nil {
                value.append(contentsOf: bytes)
                return
            }

            var cursor = bytes.startIndex
            while prefix.count < 3, cursor < bytes.endIndex {
                prefix.append(bytes[cursor])
                cursor += 1

                if prefix.count == 1,
                   ATTValueDelivery(rawValue: prefix[0]) == nil {
                    prefix.removeAll(keepingCapacity: false)
                    isDiscarding = true
                    return
                }
            }

            if delivery == nil, prefix.count == 3 {
                delivery = ATTValueDelivery(rawValue: prefix[0])
                attributeHandle = UInt16(prefix[1]) | (UInt16(prefix[2]) << 8)
                prefix.removeAll(keepingCapacity: false)
            }

            if delivery != nil, cursor < bytes.endIndex {
                value.append(contentsOf: bytes[cursor..<bytes.endIndex])
            }
        }
    }

    public private(set) var statistics = PacketLoggerATTParserStatistics()

    private let maximumRecordBodyLength: Int
    private var recordBuffer: [UInt8] = []
    private var inflight: [UInt16: InflightL2CAPPDU] = [:]

    /// - Parameter maximumRecordBodyLength: A corruption guard for the outer
    ///   PacketLogger framing. The default is well above the maximum HCI ACL
    ///   packet while keeping a bogus length from retaining unbounded input.
    public init(maximumRecordBodyLength: Int = 1_048_576) {
        self.maximumRecordBodyLength = max(
            Self.minimumRecordBodyLength,
            maximumRecordBodyLength
        )
    }

    public var bufferedByteCount: Int { recordBuffer.count }
    public var inflightPDUCount: Int { inflight.count }

    /// Decodes one `packet` data blob delivered by macOS's private
    /// BTPacketLogger XPC service.
    ///
    /// macOS 26 can deliver either a complete PacketLogger record or only the
    /// live HCI packet buffer. The latter has no PacketLogger timestamp/header
    /// and may optionally carry a one-byte PacketLogger/H4 type prefix. Raw
    /// buffers are accepted only when they are a complete ACL packet carrying
    /// one server-to-client ATT notification/indication. This deliberately
    /// rejects directionless fragments and unrelated controller traffic.
    public mutating func appendXPCPacket(_ blob: Data) -> [PacketLoggerATTValue] {
        statistics.xpcBlobsSeen += 1

        if Self.isCompletePacketLoggerRecord(blob) {
            return append(blob)
        }

        guard let acl = Self.completeInboundATTACLPacket(in: blob) else {
            statistics.ignoredXPCBlobs += 1
            return []
        }

        statistics.normalizedRawACLPackets += 1
        return append(Self.packetLoggerRecord(forInboundACL: acl))
    }

    /// Appends arbitrary PacketLogger bytes and returns every ATT value that
    /// became complete during this call.
    public mutating func append(_ bytes: Data) -> [PacketLoggerATTValue] {
        guard !bytes.isEmpty else { return [] }

        recordBuffer.append(contentsOf: bytes)
        var output: [PacketLoggerATTValue] = []
        var cursor = 0

        while recordBuffer.count - cursor >= 4 {
            let bodyLength = Int(Self.bigEndianUInt32(recordBuffer, at: cursor))
            guard bodyLength >= Self.minimumRecordBodyLength,
                  bodyLength <= maximumRecordBodyLength else {
                statistics.malformedRecords += 1
                recordBuffer.removeAll(keepingCapacity: true)
                inflight.removeAll(keepingCapacity: true)
                return output
            }

            let recordLength = 4 + bodyLength
            guard recordBuffer.count - cursor >= recordLength else { break }

            let recordStart = cursor
            let recordEnd = cursor + recordLength
            parseCompleteRecord(
                recordBuffer[recordStart..<recordEnd],
                into: &output
            )
            cursor = recordEnd
        }

        if cursor > 0 {
            recordBuffer.removeFirst(cursor)
        }
        return output
    }

    /// Drops buffered framing, fragment state, and diagnostic counters.
    public mutating func reset() {
        recordBuffer.removeAll(keepingCapacity: true)
        inflight.removeAll(keepingCapacity: true)
        statistics = PacketLoggerATTParserStatistics()
    }

    /// Drops fragments belonging to one disconnected ephemeral ACL handle.
    public mutating func discardConnection(_ connectionHandle: UInt16) {
        inflight.removeValue(forKey: connectionHandle & 0x0FFF)
    }

    private mutating func parseCompleteRecord(
        _ record: ArraySlice<UInt8>,
        into output: inout [PacketLoggerATTValue]
    ) {
        statistics.recordsSeen += 1
        expireStaleInflightPDUs()

        // Four-byte length + eight-byte timestamp. The timestamp is skipped,
        // never retained, and never included in diagnostics.
        let typeIndex = record.startIndex + 12
        guard record[typeIndex] == Self.inboundACLRecordType else {
            statistics.ignoredRecords += 1
            return
        }

        statistics.inboundACLPacketsSeen += 1
        let payloadStart = typeIndex + 1
        let payload = record[payloadStart..<record.endIndex]
        guard payload.count >= 4 else {
            statistics.malformedACLPackets += 1
            return
        }

        let handleField = Self.littleEndianUInt16(payload, at: payload.startIndex)
        let connectionHandle = handleField & 0x0FFF
        let packetBoundary = UInt8((handleField >> 12) & 0x03)
        let declaredLength = Int(Self.littleEndianUInt16(payload, at: payload.startIndex + 2))
        guard declaredLength == payload.count - 4 else {
            statistics.malformedACLPackets += 1
            inflight.removeValue(forKey: connectionHandle)
            return
        }

        let aclData = payload[(payload.startIndex + 4)..<payload.endIndex]
        switch packetBoundary {
        case 0b00, 0b10, 0b11:
            parseL2CAPStart(
                aclData,
                connectionHandle: connectionHandle,
                into: &output
            )
        case 0b01:
            parseL2CAPContinuation(
                aclData,
                connectionHandle: connectionHandle,
                into: &output
            )
        default:
            // Two bits make this unreachable; keep the switch exhaustive if
            // the representation changes.
            statistics.malformedACLPackets += 1
        }
    }

    private mutating func parseL2CAPStart(
        _ aclData: ArraySlice<UInt8>,
        connectionHandle: UInt16,
        into output: inout [PacketLoggerATTValue]
    ) {
        // A new start supersedes an abandoned fragment on the same ACL link.
        if inflight.removeValue(forKey: connectionHandle) != nil {
            statistics.discardedL2CAPPDUs += 1
        }

        guard aclData.count >= 4 else {
            statistics.malformedACLPackets += 1
            return
        }

        let payloadLength = Int(Self.littleEndianUInt16(aclData, at: aclData.startIndex))
        let cid = Self.littleEndianUInt16(aclData, at: aclData.startIndex + 2)
        guard cid == Self.attCID else {
            // There is no reason to retain fragmented controller-wide data
            // from non-ATT channels. Subsequent continuations are discarded.
            statistics.discardedL2CAPPDUs += 1
            return
        }
        guard payloadLength <= Self.maximumInspectedATTPayloadLength else {
            statistics.discardedL2CAPPDUs += 1
            return
        }
        let initialPayload = aclData[(aclData.startIndex + 4)..<aclData.endIndex]
        guard initialPayload.count <= payloadLength else {
            statistics.malformedACLPackets += 1
            statistics.discardedL2CAPPDUs += 1
            return
        }

        var pdu = InflightL2CAPPDU(
            expectedPayloadLength: payloadLength,
            cid: cid,
            createdAtRecord: statistics.recordsSeen
        )
        guard pdu.append(initialPayload) else {
            statistics.malformedACLPackets += 1
            statistics.discardedL2CAPPDUs += 1
            return
        }

        if pdu.isComplete {
            complete(pdu, connectionHandle: connectionHandle, into: &output)
        } else {
            guard inflight.count < Self.maximumInflightPDUCount else {
                statistics.discardedL2CAPPDUs += 1
                return
            }
            inflight[connectionHandle] = pdu
        }
    }

    private mutating func parseL2CAPContinuation(
        _ aclData: ArraySlice<UInt8>,
        connectionHandle: UInt16,
        into output: inout [PacketLoggerATTValue]
    ) {
        guard var pdu = inflight.removeValue(forKey: connectionHandle) else {
            statistics.discardedL2CAPPDUs += 1
            return
        }

        guard pdu.append(aclData) else {
            statistics.malformedACLPackets += 1
            statistics.discardedL2CAPPDUs += 1
            return
        }

        if pdu.isComplete {
            complete(pdu, connectionHandle: connectionHandle, into: &output)
        } else {
            inflight[connectionHandle] = pdu
        }
    }

    private mutating func complete(
        _ pdu: InflightL2CAPPDU,
        connectionHandle: UInt16,
        into output: inout [PacketLoggerATTValue]
    ) {
        guard let delivery = pdu.accumulator.delivery,
              let attributeHandle = pdu.accumulator.attributeHandle else {
            statistics.discardedL2CAPPDUs += 1
            return
        }

        output.append(PacketLoggerATTValue(
            connectionHandle: connectionHandle,
            attributeHandle: attributeHandle,
            delivery: delivery,
            value: pdu.accumulator.value
        ))
        statistics.completedATTValues += 1
    }

    private mutating func expireStaleInflightPDUs() {
        let currentRecord = statistics.recordsSeen
        let staleHandles = inflight.compactMap { handle, pdu in
            currentRecord - pdu.createdAtRecord > Self.maximumInflightRecordAge
                ? handle
                : nil
        }
        for handle in staleHandles {
            inflight.removeValue(forKey: handle)
            statistics.discardedL2CAPPDUs += 1
        }
    }

    private static func bigEndianUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    private static func isCompletePacketLoggerRecord(_ data: Data) -> Bool {
        guard data.count >= 13 else { return false }
        let bytes = [UInt8](data.prefix(4))
        let bodyLength = Int(bigEndianUInt32(bytes, at: 0))
        return bodyLength >= minimumRecordBodyLength
            && bodyLength <= Int.max - 4
            && bodyLength + 4 == data.count
    }

    /// Returns an exact, complete inbound ATT ACL packet from one of the live
    /// service representations. No fragment or unrelated payload is retained.
    private static func completeInboundATTACLPacket(in blob: Data) -> Data? {
        // Direction-known variants may be fragmented; the tightly bounded
        // stream parser above will retain only ATT state for a short record
        // window. PacketLogger uses 0x03 for inbound ACL.
        if blob.first == inboundACLRecordType {
            let typed = blob.dropFirstData()
            if isStructurallyValidACL(typed) { return typed }
        }
        if blob.count >= 9, blob[8] == inboundACLRecordType {
            let timestampAndType = blob.dropFirstData(9)
            if isStructurallyValidACL(timestampAndType) {
                return timestampAndType
            }
        }

        // H4 0x02 and bare ACL buffers do not carry direction. Accept only a
        // complete ATT notification/indication, never a directionless fragment.
        if blob.first == 0x02 {
            let h4 = blob.dropFirstData()
            if isCompleteInboundATTACL(h4) { return h4 }
        }
        if isCompleteInboundATTACL(blob) { return blob }
        return nil
    }

    private static func isStructurallyValidACL(_ packet: Data) -> Bool {
        guard packet.count >= 4 else { return false }
        let bytes = [UInt8](packet)
        let declaredLength = Int(UInt16(bytes[2]) | (UInt16(bytes[3]) << 8))
        return declaredLength == bytes.count - 4
    }

    private static func isCompleteInboundATTACL(_ packet: Data) -> Bool {
        guard packet.count >= 11 else { return false }
        let bytes = [UInt8](packet)
        let handleField = UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)
        let packetBoundary = UInt8((handleField >> 12) & 0x03)
        guard packetBoundary == 0b00
                || packetBoundary == 0b10
                || packetBoundary == 0b11 else { return false }

        let aclLength = Int(UInt16(bytes[2]) | (UInt16(bytes[3]) << 8))
        guard aclLength == bytes.count - 4, aclLength >= 7 else { return false }

        let l2capLength = Int(UInt16(bytes[4]) | (UInt16(bytes[5]) << 8))
        let cid = UInt16(bytes[6]) | (UInt16(bytes[7]) << 8)
        guard cid == attCID,
              l2capLength == aclLength - 4,
              l2capLength >= 3 else { return false }

        return ATTValueDelivery(rawValue: bytes[8]) != nil
    }

    private static func packetLoggerRecord(forInboundACL acl: Data) -> Data {
        let bodyLength = 9 + acl.count
        precondition(bodyLength <= Int(UInt32.max))
        let length = UInt32(bodyLength)
        var record = Data([
            UInt8(truncatingIfNeeded: length >> 24),
            UInt8(truncatingIfNeeded: length >> 16),
            UInt8(truncatingIfNeeded: length >> 8),
            UInt8(truncatingIfNeeded: length),
        ])
        record.append(contentsOf: repeatElement(0, count: 8))
        record.append(inboundACLRecordType)
        record.append(acl)
        return record
    }

    private static func littleEndianUInt16<C: Collection>(
        _ bytes: C,
        at offset: C.Index
    ) -> UInt16 where C.Element == UInt8, C.Index == Int {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }
}

private extension Data {
    func dropFirstData(_ count: Int = 1) -> Data {
        Data(dropFirst(count))
    }
}

/// Pure policy for the lifetime of the private Remote Audio transport. Keeping
/// this decision independent of AppKit/XPC makes the privacy-critical boundary
/// hostlessly testable.
public enum RemoteAudioTransportPhase: Equatable, Sendable {
    case stopped
    case connecting
    case authorizationRequired
    case ready
    case failed
}

public enum RemoteAudioTransportSessionPolicy {
    /// A confirmed transport remains owned while Remote Audio is enabled. An
    /// in-progress handshake also remains open; authorization-required and
    /// terminal states must not silently reconnect.
    public static func keepsConnectionOpen(
        listenerEnabled: Bool,
        phase: RemoteAudioTransportPhase
    ) -> Bool {
        guard listenerEnabled else { return false }
        return phase == .connecting || phase == .ready
    }

    /// A Siri press can queue during a handshake only after this process has
    /// consumed its single explicit authorization attempt. A cold preflight
    /// must never turn a button press into authorization UI.
    public static func acceptsMicrophonePress(
        listenerEnabled: Bool,
        phase: RemoteAudioTransportPhase,
        authorizationAttemptAvailable: Bool,
        authorizationRequestPending: Bool
    ) -> Bool {
        guard listenerEnabled else { return false }
        // Between the UI action and delivery of the daemon's initial
        // RequiresAuth response, the service still needs to dispatch the one
        // explicit Authorization Services transaction. Reject Siri here so
        // that transition cannot silently clear an accepted held request.
        guard !authorizationRequestPending else { return false }
        if phase == .ready { return true }
        return phase == .connecting && !authorizationAttemptAvailable
    }
}

/// XPC reports errors both to the connection's event handler and to an
/// individual request's reply handler. Only the former proves that the live
/// transport ended. A private service that answers on its event stream may
/// close an unused reply transaction even while the primary connection stays
/// valid, so reply errors must defer to the event handler or the existing
/// bounded response timeout.
public enum RemoteAudioXPCErrorOrigin: Equatable, Sendable {
    case connectionEvent
    case requestReply
}

public enum RemoteAudioXPCErrorDisposition: Equatable, Sendable {
    case failTransport
    case awaitConnectionEventOrResponseTimeout
}

public enum RemoteAudioXPCErrorPolicy {
    public static func disposition(
        for origin: RemoteAudioXPCErrorOrigin
    ) -> RemoteAudioXPCErrorDisposition {
        switch origin {
        case .connectionEvent:
            return .failTransport
        case .requestReply:
            return .awaitConnectionEventOrResponseTimeout
        }
    }
}
