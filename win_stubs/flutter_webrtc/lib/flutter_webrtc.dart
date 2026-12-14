library flutter_webrtc;

import 'dart:async';
import 'package:flutter/widgets.dart';

/// Заглушка для Windows-сборки: бинарник libwebrtc на этом канале не
/// скачивается, звонки в мессенджере на Windows недоступны. API повторяет
/// основные типы flutter_webrtc, чтобы код собирался без изменений.
enum RTCPeerConnectionState {
  RTCPeerConnectionStateNew,
  RTCPeerConnectionStateConnecting,
  RTCPeerConnectionStateConnected,
  RTCPeerConnectionStateDisconnected,
  RTCPeerConnectionStateFailed,
  RTCPeerConnectionStateClosed,
}

enum RTCDataChannelState {
  RTCDataChannelConnecting,
  RTCDataChannelOpen,
  RTCDataChannelClosing,
  RTCDataChannelClosed,
}

class RTCSessionDescription {
  const RTCSessionDescription(this.sdp, this.type);
  final String? sdp;
  final String? type;
}

class RTCIceCandidate {
  const RTCIceCandidate(this.candidate, this.sdpMid, this.sdpMLineIndex);
  final String? candidate;
  final String? sdpMid;
  final int? sdpMLineIndex;
}

class RTCDataChannelMessage {
  const RTCDataChannelMessage(this.text, {this.isBinary = false});
  final String text;
  final bool isBinary;
}

class RTCDataChannelInit {
  bool ordered = true;
  int? maxRetransmits;
  String? protocol;
  bool? negotiated;
  int? id;
}

class RTCDataChannel {
  RTCDataChannel({this.label});
  final String? label;
  RTCDataChannelState state = RTCDataChannelState.RTCDataChannelClosed;
  void Function(RTCDataChannelState state)? onDataChannelState;
  void Function(RTCDataChannelMessage message)? onMessage;
  Future<void> send(RTCDataChannelMessage message) async {}
  Future<void> close() async {}
}



class MediaStream {
  List<MediaStreamTrack> getAudioTracks() => const [];
  List<MediaStreamTrack> getVideoTracks() => const [];
  List<MediaStreamTrack> getTracks() => const [];
  Future<void> dispose() async {}
}

class RTCPeerConnection {
  void Function(RTCIceCandidate candidate)? onIceCandidate;
  Future<void> setConfiguration(Map<String, dynamic> configuration) async {}
  Future<void> restartIce() async {}
  Future<List<dynamic>> getStats([dynamic selector]) async => const [];
  void Function(RTCPeerConnectionState state)? onConnectionState;
  void Function(RTCIceConnectionState state)? onIceConnectionState;
  void Function(dynamic event)? onTrack;
  void Function(RTCDataChannel channel)? onDataChannel;
  Future<RTCSessionDescription> createOffer([Map<String, dynamic>? constraints]) async =>
      const RTCSessionDescription('', 'offer');
  Future<RTCSessionDescription> createAnswer([Map<String, dynamic>? constraints]) async =>
      const RTCSessionDescription('', 'answer');
  Future<void> setLocalDescription(RTCSessionDescription description) async {}
  Future<void> setRemoteDescription(RTCSessionDescription description) async {}
  Future<void> addCandidate(RTCIceCandidate candidate) async {}
  Future<dynamic> addTrack(dynamic track, [MediaStream? stream]) async => null;
  Future<RTCDataChannel> createDataChannel(String label, [RTCDataChannelInit? init]) async =>
      RTCDataChannel(label: label);
  Future<void> close() async {}
  Future<void> dispose() async {}
  Future<List<RTCRtpSender>> getSenders() async => const [];
}

Future<RTCPeerConnection> createPeerConnection(Map<String, dynamic> configuration) async {
  return RTCPeerConnection();
}

class RTCVideoRenderer {
  Future<void> initialize() async {}
  dynamic videoElement;
  dynamic srcObject;
  bool muted = false;
  Future<void> dispose() async {}
}

class RTCVideoView extends StatelessWidget {
  const RTCVideoView(this.object,
      {super.key,
      this.mirror = false,
      this.objectFit = RTCVideoViewObjectFit.RTCVideoViewObjectFitContain});
  final RTCVideoRenderer object;
  final bool mirror;
  final RTCVideoViewObjectFit objectFit;
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

enum RTCVideoViewObjectFit { RTCVideoViewObjectFitContain, RTCVideoViewObjectFitCover }

class MediaDevices {
  Future<MediaStream> getUserMedia(Map<String, dynamic> constraints) async => MediaStream();
  Future<MediaStream> getDisplayMedia(Map<String, dynamic> constraints) async => MediaStream();
}

class _Navigator {
  final MediaDevices mediaDevices = MediaDevices();
}

final navigator = _Navigator();

Future<void> initialize() async {}

class Helper {
  static Future<void> switchCamera(MediaStreamTrack track) async {}
  static Future<void> setSpeakerphoneOn(bool on) async {}
  static Future<void> setSpeakerphoneOn2(bool on) async {}
}


enum RTCIceConnectionState {
  RTCIceConnectionStateNew,
  RTCIceConnectionStateChecking,
  RTCIceConnectionStateConnected,
  RTCIceConnectionStateCompleted,
  RTCIceConnectionStateFailed,
  RTCIceConnectionStateDisconnected,
  RTCIceConnectionStateClosed,
}

class RTCRtpEncoding {
  int? maxBitrate;
  int? maxFramerate;
  double? scaleResolutionDownBy;
  int? rid;
  bool? active;
  RTCRtpEncoding();
}

class RTCRtpSendParameters {
  String? transactionId;
  List<RTCRtpEncoding>? encodings;
  String? degradationPreference;
}

class MediaStreamTrack {
  String kind = 'audio';
  bool enabled = true;
  Future<void> setTorch(bool on) async {}
  void stop() {}
  void Function()? onEnded;
  String get id => '';
}

class RTCRtpSender {
  MediaStreamTrack? track;
  RTCRtpSendParameters parameters = RTCRtpSendParameters();
  Future<void> replaceTrack(MediaStreamTrack? track) async {}
  Future<void> setParameters(RTCRtpSendParameters parameters) async {}
}


