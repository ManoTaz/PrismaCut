import 'package:editor_de_cortes/models/project_models.dart';
import 'package:editor_de_cortes/state/timeline_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  MediaAsset makeVideoAsset() => const MediaAsset(
        id: 'vid-1',
        type: MediaType.video,
        filePath: 'C:/media/aula.mp4',
        width: 1920,
        height: 1080,
        fpsNum: 30,
        fpsDen: 1,
        sampleRate: 48000,
        channels: 2,
        durationFrames: 300,
      );

  test('Navalha (splitAtFrame) corta vídeo e áudio vinculados mantendo integridade', () {
    final ctrl = TimelineController();
    final asset = makeVideoAsset();
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);

    final vClip = ctrl.sequence.videoTracks.first.clips.first;
    ctrl.splitAtFrame(vClip.id, 120);

    final vClips = ctrl.sequence.videoTracks.first.clips;
    final aClips = ctrl.sequence.audioTracks.first.clips;
    expect(vClips.length, 2);
    expect(aClips.length, 2);

    expect(vClips[0].startFrame, 0);
    expect(vClips[0].endFrame, 120);
    expect(vClips[1].startFrame, 120);
    expect(vClips[1].endFrame, 300);
    expect(vClips[1].inFrame, 120);
    expect(vClips[1].linkedClipId, aClips[1].id);
  });

  test('Trim frente e trás ajusta startFrame/inFrame e endFrame/outFrame', () {
    final ctrl = TimelineController();
    final asset = makeVideoAsset();
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);

    final clipId = ctrl.sequence.videoTracks.first.clips.first.id;
    ctrl.trimClipStart(clipId, 30);
    ctrl.trimClipEnd(clipId, 250);

    final trimmed = ctrl.sequence.videoTracks.first.clips.first;
    expect(trimmed.startFrame, 30);
    expect(trimmed.inFrame, 30);
    expect(trimmed.endFrame, 250);
    expect(trimmed.outFrame, 250);
    expect(trimmed.durationFrames, 220);
  });

  test('Undo e Redo restauram estado anterior da timeline', () {
    final ctrl = TimelineController();
    final asset = makeVideoAsset();
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);
    expect(ctrl.sequence.videoTracks.first.clips.length, 1);

    final clipId = ctrl.sequence.videoTracks.first.clips.first.id;
    ctrl.splitAtFrame(clipId, 100);
    expect(ctrl.sequence.videoTracks.first.clips.length, 2);

    ctrl.undo();
    expect(ctrl.sequence.videoTracks.first.clips.length, 1);

    ctrl.redo();
    expect(ctrl.sequence.videoTracks.first.clips.length, 2);
  });

  test('applySilenceCutClips substitui por clipes de fala vinculados', () {
    final ctrl = TimelineController();
    final asset = makeVideoAsset();
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);

    ctrl.applySilenceCutClips('vid-1', [
      Clip(id: 's1', assetId: 'vid-1', startFrame: 0, endFrame: 60, inFrame: 0, outFrame: 60),
      Clip(id: 's2', assetId: 'vid-1', startFrame: 60, endFrame: 150, inFrame: 120, outFrame: 210),
    ]);

    expect(ctrl.sequence.videoTracks.first.clips.length, 2);
    expect(ctrl.sequence.audioTracks.first.clips.length, 2);
    expect(ctrl.sequence.durationFrames, 150);
  });

  test('Shuttle (J/K/L) e stepFrame controlam velocidade e playhead', () {
    final ctrl = TimelineController();
    ctrl.shuttle(forward: true);
    expect(ctrl.isPlaying, isTrue);
    expect(ctrl.playbackSpeed, 1.0);

    ctrl.shuttle(forward: true);
    expect(ctrl.playbackSpeed, 2.0);

    ctrl.shuttle(forward: false);
    expect(ctrl.playbackSpeed, -2.0);

    ctrl.stepFrame(5);
    expect(ctrl.isPlaying, isFalse);
    expect(ctrl.playheadFrame, 5);
  });

  test('moveClip desloca clipe e vínculo horizontalmente e entre faixas', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(
      id: 'v1',
      type: MediaType.video,
      filePath: '/tmp/v.mp4',
      channels: 2,
      durationFrames: 120,
    );
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);

    final vClip = ctrl.sequence.videoTracks[0].clips.first;
    final v2Id = ctrl.sequence.videoTracks[1].id;
    ctrl.moveClip(vClip.id, newStartFrame: 30, targetTrackId: v2Id, targetIsVideo: true);

    expect(ctrl.sequence.videoTracks[0].clips, isEmpty);
    expect(ctrl.sequence.videoTracks[1].clips.first.startFrame, 30);
    expect(ctrl.sequence.audioTracks[0].clips.first.startFrame, 30);
  });

  test('linkSelectedClips e unlinkSelectedClips vinculam múltiplos áudios e vídeos', () {
    final ctrl = TimelineController();
    final vAsset = MediaAsset(id: 'v1', type: MediaType.video, filePath: '/tmp/v.mp4', channels: 0, durationFrames: 100);
    final aAsset = MediaAsset(id: 'a1', type: MediaType.audio, filePath: '/tmp/a.wav', channels: 2, durationFrames: 100);
    ctrl.registerAsset(vAsset);
    ctrl.registerAsset(aAsset);
    ctrl.addAssetToTrack(vAsset, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);
    ctrl.addAssetToTrack(aAsset, startFrame: 0, targetTrackId: 'a1', targetIsVideo: false);
    ctrl.addAssetToTrack(aAsset, startFrame: 0, targetTrackId: 'a2', targetIsVideo: false);

    final vc = ctrl.sequence.videoTracks[0].clips.first;
    final ac1 = ctrl.sequence.audioTracks[0].clips.first;
    final ac2 = ctrl.sequence.audioTracks[1].clips.first;

    ctrl.selectClip(vc.id, additive: false);
    ctrl.selectClip(ac1.id, additive: true);
    ctrl.selectClip(ac2.id, additive: true);
    ctrl.linkSelectedClips();

    final groupId = ctrl.sequence.videoTracks[0].clips.first.linkGroupId;
    expect(groupId, isNotNull);
    expect(ctrl.sequence.audioTracks[0].clips.first.linkGroupId, groupId);
    expect(ctrl.sequence.audioTracks[1].clips.first.linkGroupId, groupId);

    ctrl.moveClip(vc.id, newStartFrame: 25);
    expect(ctrl.sequence.audioTracks[0].clips.first.startFrame, 25);
    expect(ctrl.sequence.audioTracks[1].clips.first.startFrame, 25);

    ctrl.unlinkSelectedClips();
    expect(ctrl.sequence.videoTracks[0].clips.first.linkGroupId, isNull);
  });

  test('splitAllAtPlayhead corta todos os clipes sob a agulha em 1 passo de undo', () {
    final ctrl = TimelineController();
    final vAsset = MediaAsset(id: 'v1', type: MediaType.video, filePath: '/tmp/v.mp4', channels: 2, durationFrames: 120);
    ctrl.registerAsset(vAsset);
    ctrl.addAssetToTimeline(vAsset, startFrame: 0);
    ctrl.setPlayhead(60);
    ctrl.splitAllAtPlayhead();

    expect(ctrl.sequence.videoTracks[0].clips.length, 2);
    expect(ctrl.sequence.audioTracks[0].clips.length, 2);

    ctrl.undo();
    expect(ctrl.sequence.videoTracks[0].clips.length, 1);
    expect(ctrl.sequence.audioTracks[0].clips.length, 1);
  });

  test('beginUndoGroup agrupa múltiplos trims em um único undo/redo', () {
    final ctrl = TimelineController();
    final vAsset = MediaAsset(id: 'v1', type: MediaType.video, filePath: '/tmp/v.mp4', channels: 0, durationFrames: 100);
    ctrl.registerAsset(vAsset);
    ctrl.addAssetToTimeline(vAsset, startFrame: 0);

    final clipId = ctrl.sequence.videoTracks[0].clips.first.id;
    ctrl.beginUndoGroup();
    ctrl.trimClipStart(clipId, 5);
    ctrl.trimClipStart(clipId, 10);
    ctrl.trimClipStart(clipId, 15);
    ctrl.endUndoGroup();

    expect(ctrl.sequence.videoTracks[0].clips.first.startFrame, 15);
    ctrl.undo();
    expect(ctrl.sequence.videoTracks[0].clips.first.startFrame, 0);
    ctrl.redo();
    expect(ctrl.sequence.videoTracks[0].clips.first.startFrame, 15);
  });

  test('sobrepor clipe na mesma faixa com moveClip faz overwrite em vez de duplicar espaço', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(id: 'v1', type: MediaType.video, filePath: '/tmp/v.mp4', channels: 0, durationFrames: 100);
    final asset2 = MediaAsset(id: 'v2', type: MediaType.video, filePath: '/tmp/v2.mp4', channels: 0, durationFrames: 40);
    ctrl.registerAsset(asset);
    ctrl.registerAsset(asset2);
    ctrl.addAssetToTrack(asset, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);
    ctrl.addAssetToTrack(asset2, startFrame: 120, targetTrackId: 'v1', targetIsVideo: true);
    final clip2Id = ctrl.sequence.videoTracks[0].clips.last.id;
    ctrl.moveClip(clip2Id, newStartFrame: 30, targetTrackId: 'v1', targetIsVideo: true);

    final clips = ctrl.sequence.videoTracks[0].clips;
    expect(clips.length, 3);
    expect(clips[0].startFrame, 0);
    expect(clips[0].endFrame, 30);
    expect(clips[1].startFrame, 30);
    expect(clips[1].endFrame, 70);
    expect(clips[2].startFrame, 70);
    expect(clips[2].endFrame, 100);
  });

  test('snapFrame encaixa magneticamente quando habilitado', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(id: 'v1', type: MediaType.video, filePath: '/tmp/v.mp4', channels: 0, durationFrames: 100);
    ctrl.registerAsset(asset);
    ctrl.addAssetToTrack(asset, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);

    expect(ctrl.snapFrame(103), 100);
    ctrl.toggleSnapping();
    expect(ctrl.snappingEnabled, isFalse);
    expect(ctrl.snapFrame(103), 103);
  });

  test('jumpToNextCut, jumpToPreviousCut e toggleTrackSolo funcionam', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(id: 'v1', type: MediaType.video, filePath: '/tmp/v.mp4', channels: 2, durationFrames: 120);
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);
    ctrl.setPlayhead(60);
    ctrl.splitAllAtPlayhead();

    ctrl.setPlayhead(0);
    ctrl.jumpToNextCut();
    expect(ctrl.playheadFrame, 60);
    ctrl.jumpToNextCut();
    expect(ctrl.playheadFrame, 120);
    ctrl.jumpToPreviousCut();
    expect(ctrl.playheadFrame, 60);

    ctrl.toggleTrackSolo('a1', isVideo: false);
    expect(ctrl.sequence.audioTracks[0].solo, isTrue);
  });

  test('trimClipEnd extende todos os clipes selecionados juntos', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(id: 'v1', type: MediaType.video, filePath: '/tmp/v.mp4', channels: 2, durationFrames: 200);
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);
    final vc = ctrl.sequence.videoTracks[0].clips.first;
    final ac = ctrl.sequence.audioTracks[0].clips.first;

    ctrl.trimClipEnd(vc.id, 100);
    expect(ctrl.sequence.videoTracks[0].clips.first.endFrame, 100);
    expect(ctrl.sequence.audioTracks[0].clips.first.endFrame, 100);

    ctrl.selectClips([vc.id, ac.id]);
    ctrl.trimClipEnd(vc.id, 140);
    expect(ctrl.sequence.videoTracks[0].clips.first.endFrame, 140);
    expect(ctrl.sequence.audioTracks[0].clips.first.endFrame, 140);
  });

  test('closeAllGaps e removeAsset funcionam corretamente', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(id: 'v1', type: MediaType.video, filePath: '/tmp/v.mp4', channels: 0, durationFrames: 50);
    ctrl.registerAsset(asset);
    ctrl.addAssetToTrack(asset, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);
    ctrl.addAssetToTrack(asset, startFrame: 80, targetTrackId: 'v1', targetIsVideo: true);

    ctrl.closeAllGaps();
    final clips = ctrl.sequence.videoTracks[0].clips;
    expect(clips[0].startFrame, 0);
    expect(clips[1].startFrame, 50);

    ctrl.removeAsset('v1');
    expect(ctrl.project.assets, isEmpty);
    expect(ctrl.sequence.videoTracks[0].clips, isEmpty);
  });

  test('rippleDeleteSelectedClips remove e puxa clipes posteriores', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(id: 'v1', type: MediaType.video, filePath: '/tmp/v.mp4', channels: 0, durationFrames: 40);
    ctrl.registerAsset(asset);
    ctrl.addAssetToTrack(asset, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);
    ctrl.addAssetToTrack(asset, startFrame: 40, targetTrackId: 'v1', targetIsVideo: true);
    ctrl.addAssetToTrack(asset, startFrame: 80, targetTrackId: 'v1', targetIsVideo: true);

    final middle = ctrl.sequence.videoTracks[0].clips[1];
    ctrl.selectClip(middle.id);
    ctrl.rippleDeleteSelectedClips();

    final clips = ctrl.sequence.videoTracks[0].clips;
    expect(clips.length, 2);
    expect(clips[0].startFrame, 0);
    expect(clips[1].startFrame, 40);
  });

  test('trimStartToPlayhead (Q) e trimEndToPlayhead (W) aparam na agulha', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(id: 'v1', type: MediaType.video, filePath: '/tmp/v.mp4', channels: 2, durationFrames: 120);
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);

    ctrl.setPlayhead(20);
    ctrl.trimStartToPlayhead();
    expect(ctrl.sequence.videoTracks[0].clips.first.startFrame, 20);
    expect(ctrl.sequence.videoTracks[0].clips.first.inFrame, 20);
    expect(ctrl.sequence.audioTracks[0].clips.first.startFrame, 20);

    ctrl.setPlayhead(90);
    ctrl.trimEndToPlayhead();
    expect(ctrl.sequence.videoTracks[0].clips.first.endFrame, 90);
    expect(ctrl.sequence.videoTracks[0].clips.first.outFrame, 90);
  });

  test('applySilenceCutToRange preserva clipes fora do intervalo I/O', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(id: 'v1', type: MediaType.video, filePath: '/tmp/v.mp4', channels: 2, durationFrames: 200);
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);

    // Recorta apenas o trecho [50, 150] mantendo dois trechos de fala de 20 frames cada (total 40)
    ctrl.applySilenceCutToRange(
      50,
      150,
      'v1',
      [
        Clip(id: 's1', assetId: 'v1', startFrame: 0, endFrame: 20, inFrame: 55, outFrame: 75),
        Clip(id: 's2', assetId: 'v1', startFrame: 20, endFrame: 40, inFrame: 110, outFrame: 130),
      ],
      rippleDelete: true,
    );

    final vClips = ctrl.sequence.videoTracks[0].clips;
    // Esperado: [0..50], [50..70], [70..90], [90..140] (o trecho [150..200] puxado 60 frames)
    expect(vClips.length, 4);
    expect(vClips[0].startFrame, 0);
    expect(vClips[0].endFrame, 50);
    expect(vClips[1].startFrame, 50);
    expect(vClips[1].endFrame, 70);
    expect(vClips[2].startFrame, 70);
    expect(vClips[2].endFrame, 90);
    expect(vClips[3].startFrame, 90);
    expect(vClips[3].endFrame, 140);
  });

  test('moveClip move todos os clipes selecionados juntos', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(id: 'v1', type: MediaType.video, filePath: '/tmp/v.mp4', channels: 0, durationFrames: 30);
    ctrl.registerAsset(asset);
    ctrl.addAssetToTrack(asset, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);
    ctrl.addAssetToTrack(asset, startFrame: 50, targetTrackId: 'v1', targetIsVideo: true);

    final c1 = ctrl.sequence.videoTracks[0].clips[0];
    final c2 = ctrl.sequence.videoTracks[0].clips[1];
    ctrl.selectClips([c1.id, c2.id]);
    ctrl.moveClip(c1.id, newStartFrame: 20);

    expect(ctrl.sequence.videoTracks[0].clips[0].startFrame, 20);
    expect(ctrl.sequence.videoTracks[0].clips[1].startFrame, 70);
  });

  test('createCompositionFromSelection, switchSequenceTab e setClipMulticam funcionam', () {
    final ctrl = TimelineController();
    final cam1 = MediaAsset(id: 'c1', type: MediaType.video, filePath: '/tmp/c1.mp4', channels: 0, durationFrames: 100);
    final cam2 = MediaAsset(id: 'c2', type: MediaType.video, filePath: '/tmp/c2.mp4', channels: 0, durationFrames: 100);
    ctrl.registerAsset(cam1);
    ctrl.registerAsset(cam2);
    ctrl.addAssetToTrack(cam1, startFrame: 10, targetTrackId: 'v1', targetIsVideo: true);
    ctrl.addAssetToTrack(cam2, startFrame: 10, targetTrackId: 'v2', targetIsVideo: true);

    final v1Clip = ctrl.sequence.videoTracks[0].clips.first;
    final v2Clip = ctrl.sequence.videoTracks[1].clips.first;
    ctrl.selectClips([v1Clip.id, v2Clip.id]);
    ctrl.createCompositionFromSelection(name: 'Multicam');

    expect(ctrl.project.compositions.length, 1);
    final compClip = ctrl.sequence.videoTracks[0].clips.first;
    expect(compClip.startFrame, 10);

    ctrl.setClipMulticam(compClip.id, isMulticam: true, activeCameraTrackIndex: 1);
    expect(ctrl.sequence.videoTracks[0].clips.first.isMulticam, isTrue);
    expect(ctrl.sequence.videoTracks[0].clips.first.activeCameraTrackIndex, 1);

    final compId = ctrl.project.compositions.first.id;
    ctrl.switchSequenceTab(compId, targetPlayheadFrame: 15);
    expect(ctrl.activeSequenceId, compId);
    expect(ctrl.playheadFrame, 15);
    expect(ctrl.sequence.videoTracks.length, 2);

    ctrl.switchSequenceTab(ctrl.project.sequence.id);
    ctrl.setPlayhead(25);
    ctrl.switchMulticamAngleAtPlayhead(0);
    expect(ctrl.sequence.videoTracks[0].clips.first.activeCameraTrackIndex, 0);
  });

  test('setTrackHeightById, setSelectedClipsLabel e marcadores funcionam e sobrevivem ao split', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(id: 'v1', type: MediaType.video, filePath: '/tmp/v.mp4', channels: 0, durationFrames: 120);
    ctrl.registerAsset(asset);
    ctrl.addAssetToTrack(asset, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);

    ctrl.setTrackHeightById('v1', 96.0, isVideo: true);
    expect(ctrl.sequence.videoTracks[0].height, 96.0);

    final clip = ctrl.sequence.videoTracks[0].clips.first;
    ctrl.selectClip(clip.id);
    ctrl.setSelectedClipsLabel('Mango');
    expect(ctrl.sequence.videoTracks[0].clips.first.labelColor, 'Mango');

    ctrl.addMarkerToClip(clip.id, sourceFrame: 80, title: 'Erro', description: 'Refazer');
    expect(ctrl.sequence.videoTracks[0].clips.first.markers.length, 1);

    // Cortar no frame 60: o marcador em 80 deve ir apenas para a metade direita
    ctrl.setPlayhead(60);
    ctrl.splitAllAtPlayhead();
    final clips = ctrl.sequence.videoTracks[0].clips;
    expect(clips[0].markers, isEmpty);
    expect(clips[1].markers.length, 1);
    expect(clips[1].markers.first.title, 'Erro');
  });

  test('setClipTransform e applyTransformPreset aplicam somente atributos configurados', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(id: 'v1', type: MediaType.video, filePath: '/tmp/v.mp4', channels: 0, durationFrames: 100);
    ctrl.registerAsset(asset);
    ctrl.addAssetToTrack(asset, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);

    final clipId = ctrl.sequence.videoTracks[0].clips.first.id;
    ctrl.setClipTransform(clipId, scale: 1.5, posX: 100, posY: -50, rotationDeg: 15);
    var c = ctrl.sequence.videoTracks[0].clips.first;
    expect(c.scale, 1.5);
    expect(c.posX, 100);

    // Preset que altera apenas posição, mantendo escala=1.5 e rotação=15
    const posOnlyPreset = TransformPreset(id: 'p1', name: 'Canto', posX: 300, posY: 200);
    ctrl.applyTransformPreset(clipId, posOnlyPreset);
    c = ctrl.sequence.videoTracks[0].clips.first;
    expect(c.posX, 300);
    expect(c.posY, 200);
    expect(c.scale, 1.5);
    expect(c.rotationDeg, 15);
  });

  test('F1: toggleDisableSelectedClips alterna disabled respeitando lock e splits preservam disabled', () {
    final ctrl = TimelineController();
    final asset = makeVideoAsset();
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);

    final vClip = ctrl.sequence.videoTracks[0].clips.first;
    final aClip = ctrl.sequence.audioTracks[0].clips.first;

    // Bloqueia A1 e seleciona ambos V1 e A1
    ctrl.toggleTrackLock('a1', isVideo: false);
    ctrl.selectClips([vClip.id, aClip.id]);
    ctrl.toggleDisableSelectedClips();

    expect(ctrl.sequence.videoTracks[0].clips.first.disabled, isTrue);
    expect(ctrl.sequence.audioTracks[0].clips.first.disabled, isFalse);

    // Split em V1 preserva disabled: true na metade esquerda e direita
    ctrl.splitAtFrame(vClip.id, 100);
    expect(ctrl.sequence.videoTracks[0].clips[0].disabled, isTrue);
    expect(ctrl.sequence.videoTracks[0].clips[1].disabled, isTrue);

    // splitAllAtPlayhead preserva disabled: true
    ctrl.setPlayhead(200);
    ctrl.splitAllAtPlayhead();
    expect(ctrl.sequence.videoTracks[0].clips.length, 3);
    expect(ctrl.sequence.videoTracks[0].clips.every((c) => c.disabled), isTrue);

    // Desbloqueia A1, seleciona ambos e alterna: como V1 está disabled e A1 enabled, ambos ficam disabled
    ctrl.toggleTrackLock('a1', isVideo: false);
    final vFirst = ctrl.sequence.videoTracks[0].clips.first;
    final aFirst = ctrl.sequence.audioTracks[0].clips.first;
    ctrl.selectClips([vFirst.id, aFirst.id]);
    ctrl.toggleDisableSelectedClips();
    expect(ctrl.sequence.videoTracks[0].clips.first.disabled, isTrue);
    expect(ctrl.sequence.audioTracks[0].clips.first.disabled, isTrue);

    // Novo toggle reativa ambos em 1 passo de undo
    ctrl.toggleDisableSelectedClips();
    expect(ctrl.sequence.videoTracks[0].clips.first.disabled, isFalse);
    expect(ctrl.sequence.audioTracks[0].clips.first.disabled, isFalse);
    ctrl.undo();
    expect(ctrl.sequence.videoTracks[0].clips.first.disabled, isTrue);
  });

  test('F2: Track.locked bloqueia mutações e splitAtFrame não cria link pendente para faixa bloqueada', () {
    final ctrl = TimelineController();
    final asset = makeVideoAsset();
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);

    final vClip = ctrl.sequence.videoTracks[0].clips.first;
    final aClip = ctrl.sequence.audioTracks[0].clips.first;
    expect(vClip.linkedClipId, aClip.id);

    // Bloqueia A1
    ctrl.toggleTrackLock('a1', isVideo: false);
    expect(ctrl.isTrackLocked('a1', isVideo: false), isTrue);
    expect(ctrl.isClipOnLockedTrack(aClip.id), isTrue);

    // Tenta mutar clipe em A1 bloqueada -> no-op
    ctrl.setClipVolumeDb(aClip.id, -12.0);
    expect(ctrl.sequence.audioTracks[0].clips.first.volumeDb, 0.0);
    ctrl.trimClipStart(aClip.id, 30);
    expect(ctrl.sequence.audioTracks[0].clips.first.startFrame, 0);
    ctrl.moveClip(aClip.id, newStartFrame: 50);
    expect(ctrl.sequence.audioTracks[0].clips.first.startFrame, 0);

    // Tenta mover clipe de V1 para V2 bloqueada -> rejeitado
    ctrl.toggleTrackLock('v2', isVideo: true);
    ctrl.moveClip(vClip.id, newStartFrame: 20, targetTrackId: 'v2', targetIsVideo: true);
    expect(ctrl.sequence.videoTracks[0].clips.length, 1);
    expect(ctrl.sequence.videoTracks[0].clips.first.startFrame, 0);
    expect(ctrl.sequence.videoTracks[1].clips, isEmpty);

    // Tenta addAssetToTrack em V2 bloqueada -> rejeitado
    ctrl.addAssetToTrack(asset, startFrame: 0, targetTrackId: 'v2', targetIsVideo: true);
    expect(ctrl.sequence.videoTracks[1].clips, isEmpty);

    // splitAtFrame no clipe de V1 enquanto A1 vinculado está bloqueado:
    // V1 corta, A1 NÃO corta, e V1 direito tem linkedClipId == null e linkGroupId == null
    ctrl.splitAtFrame(vClip.id, 120);
    expect(ctrl.sequence.videoTracks[0].clips.length, 2);
    expect(ctrl.sequence.audioTracks[0].clips.length, 1);
    expect(ctrl.sequence.videoTracks[0].clips[1].linkedClipId, isNull);
    expect(ctrl.sequence.videoTracks[0].clips[1].linkGroupId, isNull);
  });

  test('F3: copy, paste e duplicate remapeiam links e respeitam faixas bloqueadas', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(
      id: 'v1',
      type: MediaType.video,
      filePath: '/tmp/v.mp4',
      channels: 2,
      durationFrames: 60,
    );
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);

    final vClip = ctrl.sequence.videoTracks[0].clips.first;
    final aClip = ctrl.sequence.audioTracks[0].clips.first;
    ctrl.selectClips([vClip.id, aClip.id]);
    ctrl.linkSelectedClips();
    ctrl.copySelectedClips();
    expect(ctrl.hasClipboardClips, isTrue);

    // Cola no frame 100
    ctrl.setPlayhead(100);
    ctrl.pasteClipsAtPlayhead();
    expect(ctrl.sequence.videoTracks[0].clips.length, 2);
    expect(ctrl.sequence.audioTracks[0].clips.length, 2);

    final pastedV = ctrl.sequence.videoTracks[0].clips[1];
    final pastedA = ctrl.sequence.audioTracks[0].clips[1];
    expect(pastedV.startFrame, 100);
    expect(pastedV.endFrame, 160);
    expect(pastedV.linkedClipId, pastedA.id);
    expect(pastedA.linkedClipId, pastedV.id);
    expect(pastedV.linkGroupId, isNotNull);
    expect(pastedV.linkGroupId, pastedA.linkGroupId);

    // Bloqueia A1 e duplica o par selecionado -> A1 permanece intocada, V2 e A2 recebem as cópias alinhadas e vinculadas
    ctrl.toggleTrackLock('a1', isVideo: false);
    ctrl.selectClips([pastedV.id, pastedA.id]);
    ctrl.duplicateSelectedClips();
    expect(ctrl.sequence.videoTracks.length, 2);
    expect(ctrl.sequence.videoTracks[1].clips.length, 1);
    expect(ctrl.sequence.audioTracks[0].clips.length, 2);
    expect(ctrl.sequence.audioTracks.length, 2);
    expect(ctrl.sequence.audioTracks[1].clips.length, 1);

    final dupV = ctrl.sequence.videoTracks[1].clips[0];
    final dupA = ctrl.sequence.audioTracks[1].clips[0];
    expect(dupV.startFrame, pastedV.startFrame);
    expect(dupV.endFrame, pastedV.endFrame);
    expect(dupV.linkedClipId, dupA.id);
    expect(dupA.linkedClipId, dupV.id);

    // Undo desfaz a duplicação em 1 passo
    ctrl.undo();
    expect(ctrl.sequence.videoTracks[0].clips.length, 2);
    expect(ctrl.sequence.videoTracks.length == 1 || ctrl.sequence.videoTracks[1].clips.isEmpty, isTrue);
  });

  test('F4: liftInOutRange e extractInOutRange tratam straddling, marcadores, links e faixas bloqueadas', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(
      id: 'v1',
      type: MediaType.video,
      filePath: '/tmp/v.mp4',
      channels: 2,
      durationFrames: 200,
    );
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);

    final vClip = ctrl.sequence.videoTracks[0].clips.first;
    ctrl.addMarkerToClip(vClip.id, sourceFrame: 20, title: 'M1');
    ctrl.addMarkerToClip(vClip.id, sourceFrame: 150, title: 'M2');

    // Lift [50, 100] -> divide straddling em [0..50] e [100..200]
    ctrl.setRangeIn(50);
    ctrl.setRangeOut(100);
    ctrl.liftInOutRange();

    var vClips = ctrl.sequence.videoTracks[0].clips;
    var aClips = ctrl.sequence.audioTracks[0].clips;
    expect(vClips.length, 2);
    expect(aClips.length, 2);
    expect(vClips[0].startFrame, 0);
    expect(vClips[0].endFrame, 50);
    expect(vClips[0].markers.map((m) => m.title), ['M1']);
    expect(vClips[1].startFrame, 100);
    expect(vClips[1].endFrame, 200);
    expect(vClips[1].inFrame, 100);
    expect(vClips[1].markers.map((m) => m.title), ['M2']);
    expect(vClips[1].linkedClipId, aClips[1].id);

    // Extract [20, 40] -> remove [20..40], puxa [40..50] e [100..200] 20 frames à esquerda
    ctrl.setRangeIn(20);
    ctrl.setRangeOut(40);
    ctrl.extractInOutRange();

    vClips = ctrl.sequence.videoTracks[0].clips;
    expect(vClips.length, 3);
    expect(vClips[0].startFrame, 0);
    expect(vClips[0].endFrame, 20);
    expect(vClips[1].startFrame, 20);
    expect(vClips[1].endFrame, 30);
    expect(vClips[2].startFrame, 80);
    expect(vClips[2].endFrame, 180);
    expect(ctrl.playheadFrame, 20);
    expect(ctrl.rangeInFrame, isNull);
    expect(ctrl.rangeOutFrame, isNull);

    // Lift de clipe desbloqueado completamente dentro do range limpa linkedClipId no clipe bloqueado
    final ctrl2 = TimelineController();
    ctrl2.registerAsset(asset);
    ctrl2.addAssetToTimeline(asset, startFrame: 0);
    final v2 = ctrl2.sequence.videoTracks[0].clips.first;
    final a2 = ctrl2.sequence.audioTracks[0].clips.first;
    expect(a2.linkedClipId, v2.id);
    ctrl2.toggleTrackLock('a1', isVideo: false);
    ctrl2.setRangeIn(0);
    ctrl2.setRangeOut(200);
    ctrl2.liftInOutRange();
    expect(ctrl2.sequence.videoTracks[0].clips, isEmpty);
    expect(ctrl2.sequence.audioTracks[0].clips.length, 1);
    expect(ctrl2.sequence.audioTracks[0].clips.first.linkedClipId, isNull);
  });

  test('F5: nudgeSelectedClips, selectAll/clearSelection, goToStart/End, zoomToFit e copy/paste attributes', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(
      id: 'v1',
      type: MediaType.video,
      filePath: '/tmp/v.mp4',
      channels: 0,
      durationFrames: 30,
    );
    ctrl.registerAsset(asset);
    ctrl.addAssetToTrack(asset, startFrame: 10, targetTrackId: 'v1', targetIsVideo: true);
    ctrl.addAssetToTrack(asset, startFrame: 50, targetTrackId: 'v1', targetIsVideo: true);

    final c1 = ctrl.sequence.videoTracks[0].clips[0];
    final c2 = ctrl.sequence.videoTracks[0].clips[1];

    // Nudge direita bloqueado pelo vizinho c2 em 50 (c1 termina em 40 -> só pode mover +10)
    ctrl.selectClip(c1.id);
    ctrl.nudgeSelectedClips(15);
    expect(ctrl.sequence.videoTracks[0].clips[0].startFrame, 20);
    expect(ctrl.sequence.videoTracks[0].clips[0].endFrame, 50);
    expect(ctrl.sequence.videoTracks[0].clips[1].startFrame, 50);

    // Novo nudge direita com delta efetivo 0 não empurra Undo
    ctrl.nudgeSelectedClips(5);
    ctrl.undo();
    expect(ctrl.sequence.videoTracks[0].clips[0].startFrame, 10);

    // Nudge esquerda clampeado em 0
    ctrl.nudgeSelectedClips(-25);
    expect(ctrl.sequence.videoTracks[0].clips[0].startFrame, 0);

    // Copy & Paste attributes (transform + label)
    ctrl.setClipTransform(c1.id, scale: 1.8, posX: 40, posY: -20, rotationDeg: 90);
    ctrl.selectClip(c1.id);
    ctrl.setSelectedClipsLabel('Iris');
    ctrl.setClipVolumeDb(c1.id, -6.0);
    ctrl.copyClipAttributes(c1.id);
    expect(ctrl.hasCopiedAttributes, isTrue);

    ctrl.selectClip(c2.id);
    ctrl.pasteAttributesToSelected(transform: true, volume: false, label: true);
    final updatedC2 = ctrl.sequence.videoTracks[0].clips[1];
    expect(updatedC2.scale, 1.8);
    expect(updatedC2.posX, 40);
    expect(updatedC2.rotationDeg, 90);
    expect(updatedC2.labelColor, 'Iris');
    expect(updatedC2.volumeDb, 0.0);

    // selectAllClips, clearSelection, goToStart, goToEnd, zoomToFitTrigger
    ctrl.selectAllClips();
    expect(ctrl.selectedClipIds.length, 2);
    ctrl.clearSelection();
    expect(ctrl.selectedClipIds, isEmpty);

    var zoomTriggered = 0;
    ctrl.zoomToFitTrigger.addListener(() => zoomTriggered++);
    ctrl.requestZoomToFit();
    expect(zoomTriggered, 1);

    ctrl.setPlaying(true);
    ctrl.goToEnd();
    expect(ctrl.isPlaying, isFalse);
    expect(ctrl.playheadFrame, ctrl.sequence.durationFrames);
    ctrl.goToStart();
    expect(ctrl.playheadFrame, 0);
  });

  test('R3: toggleLoopPlayback alterna loopEnabled e notifica listeners', () {
    final ctrl = TimelineController();
    var notifications = 0;
    ctrl.addListener(() => notifications++);

    expect(ctrl.loopEnabled, isFalse);
    ctrl.toggleLoopPlayback();
    expect(ctrl.loopEnabled, isTrue);
    expect(notifications, 1);

    ctrl.toggleLoopPlayback();
    expect(ctrl.loopEnabled, isFalse);
    expect(notifications, 2);
  });

  test('R3: rippleTrimStartToPlayhead e rippleTrimEndToPlayhead respeitam links, lock, colisões e undo', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(
      id: 'v1',
      type: MediaType.video,
      filePath: '/tmp/v.mp4',
      channels: 2,
      durationFrames: 100,
    );
    ctrl.registerAsset(asset);
    // Clipe principal V1/A1 vinculado em [20..100], mais clipe posterior em [120..150]
    ctrl.addAssetToTimeline(asset, startFrame: 20);
    final vClip = ctrl.sequence.videoTracks[0].clips.first;
    final aClip = ctrl.sequence.audioTracks[0].clips.first;
    ctrl.selectClips([vClip.id, aClip.id]);
    ctrl.linkSelectedClips();
    final origGroup = ctrl.sequence.videoTracks[0].clips.first.linkGroupId;

    ctrl.addMarkerToClip(vClip.id, sourceFrame: 10, title: 'Cortado');
    ctrl.addMarkerToClip(vClip.id, sourceFrame: 50, title: 'Mantido');

    final vOnlyAsset = MediaAsset(
      id: 'v_only',
      type: MediaType.video,
      filePath: '/tmp/v2.mp4',
      channels: 0,
      durationFrames: 30,
    );
    ctrl.registerAsset(vOnlyAsset);
    ctrl.addAssetToTrack(vOnlyAsset, startFrame: 140, targetTrackId: 'v1', targetIsVideo: true);

    // Shift+Q no frame 40: apara início de [20..120] para [40..120] e puxa tudo 20 frames à esquerda
    ctrl.setPlayhead(40);
    ctrl.rippleTrimStartToPlayhead();

    final vClipsAfterQ = ctrl.sequence.videoTracks[0].clips;
    final aClipsAfterQ = ctrl.sequence.audioTracks[0].clips;
    expect(vClipsAfterQ[0].startFrame, 20);
    expect(vClipsAfterQ[0].endFrame, 100);
    expect(vClipsAfterQ[0].inFrame, 20);
    expect(vClipsAfterQ[0].linkedClipId, aClipsAfterQ[0].id);
    expect(vClipsAfterQ[0].linkGroupId, origGroup);
    expect(vClipsAfterQ[0].markers.map((m) => m.title), ['Mantido']);
    expect(vClipsAfterQ[1].startFrame, 120);
    expect(vClipsAfterQ[1].endFrame, 150);
    expect(aClipsAfterQ[0].startFrame, 20);
    expect(aClipsAfterQ[0].endFrame, 100);
    expect(ctrl.playheadFrame, 20);

    // Undo / Redo em 1 passo
    ctrl.undo();
    expect(ctrl.sequence.videoTracks[0].clips[0].startFrame, 20);
    expect(ctrl.sequence.videoTracks[0].clips[0].endFrame, 120);
    expect(ctrl.sequence.videoTracks[0].clips[1].startFrame, 140);
    ctrl.redo();
    expect(ctrl.sequence.videoTracks[0].clips[1].startFrame, 120);

    // Shift+W no frame 70: apara fim de [20..100] para [20..70] e puxa [120..150] por 30 frames -> [90..120]
    ctrl.setPlayhead(70);
    ctrl.rippleTrimEndToPlayhead();
    final vClipsAfterW = ctrl.sequence.videoTracks[0].clips;
    expect(vClipsAfterW[0].startFrame, 20);
    expect(vClipsAfterW[0].endFrame, 70);
    expect(vClipsAfterW[0].outFrame, 70);
    expect(vClipsAfterW[0].linkedClipId, ctrl.sequence.audioTracks[0].clips[0].id);
    expect(vClipsAfterW[1].startFrame, 90);
    expect(vClipsAfterW[1].endFrame, 120);

    // Cenário multi-track escalonado sem colisão:
    // V1: [0..100], V2: estático [0..30] e downstream [50..80] (inicia entre playhead=40 e latestEnd=100)
    // Shift+W em 40 tem desiredShift=60, mas maxSafeShift em V2 é 50 - 30 = 20 -> não pode sobrepor [0..30]!
    final staggered = TimelineController();
    final a100 = MediaAsset(id: 'a100', type: MediaType.video, filePath: '/tmp/a100.mp4', channels: 0, durationFrames: 100);
    final a30 = MediaAsset(id: 'a30', type: MediaType.video, filePath: '/tmp/a30.mp4', channels: 0, durationFrames: 30);
    staggered.registerAsset(a100);
    staggered.registerAsset(a30);
    staggered.addAssetToTrack(a100, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);
    staggered.addAssetToTrack(a30, startFrame: 0, targetTrackId: 'v2', targetIsVideo: true);
    staggered.addAssetToTrack(a30, startFrame: 50, targetTrackId: 'v2', targetIsVideo: true);

    staggered.setPlayhead(40);
    staggered.rippleTrimEndToPlayhead();
    expect(staggered.sequence.videoTracks[0].clips[0].endFrame, 40);
    expect(staggered.sequence.videoTracks[1].clips[0].endFrame, 30);
    expect(staggered.sequence.videoTracks[1].clips[1].startFrame, 30);
    expect(staggered.sequence.videoTracks[1].clips[1].endFrame, 60);

    // Cenário Shift+Q limitado por clipe precedente em V2:
    // V1 straddle [20..100] com playhead=50 (desiredShift=30), V2 estático [0..35] e downstream [50..80] (maxSafeShift=15)
    final staggeredQ = TimelineController();
    final a80 = MediaAsset(id: 'a80', type: MediaType.video, filePath: '/tmp/a80.mp4', channels: 0, durationFrames: 80);
    final a35 = MediaAsset(id: 'a35', type: MediaType.video, filePath: '/tmp/a35.mp4', channels: 0, durationFrames: 35);
    staggeredQ.registerAsset(a80);
    staggeredQ.registerAsset(a35);
    staggeredQ.addAssetToTrack(a80, startFrame: 20, targetTrackId: 'v1', targetIsVideo: true);
    staggeredQ.addAssetToTrack(a35, startFrame: 0, targetTrackId: 'v2', targetIsVideo: true);
    staggeredQ.addAssetToTrack(a30, startFrame: 50, targetTrackId: 'v2', targetIsVideo: true);
    staggeredQ.registerAsset(a30);

    staggeredQ.setPlayhead(50);
    staggeredQ.rippleTrimStartToPlayhead();
    expect(staggeredQ.sequence.videoTracks[0].clips[0].startFrame, 35);
    expect(staggeredQ.sequence.videoTracks[1].clips[0].endFrame, 35);
    expect(staggeredQ.sequence.videoTracks[1].clips[1].startFrame, 35);
    expect(staggeredQ.playheadFrame, 35);

    // Track.locked impede mutação em faixas bloqueadas
    final lockedCtrl = TimelineController();
    lockedCtrl.registerAsset(asset);
    lockedCtrl.addAssetToTimeline(asset, startFrame: 0);
    lockedCtrl.toggleTrackLock('a1', isVideo: false);
    lockedCtrl.setPlayhead(40);
    lockedCtrl.rippleTrimStartToPlayhead();
    expect(lockedCtrl.sequence.videoTracks[0].clips[0].startFrame, 0);
    expect(lockedCtrl.sequence.videoTracks[0].clips[0].endFrame, 60);
    expect(lockedCtrl.sequence.audioTracks[0].clips[0].startFrame, 0);
    expect(lockedCtrl.sequence.audioTracks[0].clips[0].endFrame, 100);

    lockedCtrl.toggleTrackLock('v1', isVideo: true);
    lockedCtrl.setPlayhead(20);
    lockedCtrl.rippleTrimEndToPlayhead();
    expect(lockedCtrl.sequence.videoTracks[0].clips[0].endFrame, 60);
  });

  test('R3: jumpToPreviousMarker, jumpToNextMarker e seekToClipMarker navegam marcadores visíveis', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(
      id: 'v1',
      type: MediaType.video,
      filePath: '/tmp/v.mp4',
      channels: 0,
      durationFrames: 200,
    );
    ctrl.registerAsset(asset);
    ctrl.addAssetToTrack(asset, startFrame: 10, targetTrackId: 'v1', targetIsVideo: true);
    final clipId = ctrl.sequence.videoTracks[0].clips.first.id;

    // Apara início de 10 para 30 (delta = 20 => inFrame = 20, startFrame = 30)
    ctrl.trimClipStart(clipId, 30);
    // Marcador fora da janela [20..200) deve ser ignorado
    ctrl.addMarkerToClip(clipId, sourceFrame: 10, title: 'Fora');
    ctrl.addMarkerToClip(clipId, sourceFrame: 60, title: 'M1'); // timeline frame = 30 + (60 - 20) = 70
    ctrl.addMarkerToClip(clipId, sourceFrame: 120, title: 'M2'); // timeline frame = 30 + (120 - 20) = 130

    ctrl.setPlayhead(0);
    ctrl.setPlaying(true);
    ctrl.jumpToNextMarker();
    expect(ctrl.isPlaying, isFalse);
    expect(ctrl.playheadFrame, 70);

    ctrl.jumpToNextMarker();
    expect(ctrl.playheadFrame, 130);

    ctrl.jumpToNextMarker();
    expect(ctrl.playheadFrame, 130);

    ctrl.jumpToPreviousMarker();
    expect(ctrl.playheadFrame, 70);

    ctrl.jumpToPreviousMarker();
    expect(ctrl.playheadFrame, 70);

    final updatedClip = ctrl.sequence.videoTracks[0].clips.first;
    final outMarker = updatedClip.markers.firstWhere((m) => m.title == 'Fora');
    final m2 = updatedClip.markers.firstWhere((m) => m.title == 'M2');
    ctrl.seekToClipMarker(updatedClip, outMarker);
    expect(ctrl.playheadFrame, 70);
    ctrl.seekToClipMarker(updatedClip, m2);
    expect(ctrl.playheadFrame, 130);
  });

  test('R3: removeTrack e renameTrack validam vazio, lock, último item e reindexação', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(
      id: 'v1',
      type: MediaType.video,
      filePath: '/tmp/v.mp4',
      channels: 0,
      durationFrames: 50,
    );
    ctrl.registerAsset(asset);
    ctrl.addAssetToTrack(asset, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);

    // Rejeita faixa não vazia
    expect(ctrl.removeTrack('v1', isVideo: true), isFalse);

    // Rejeita faixa bloqueada
    ctrl.toggleTrackLock('v2', isVideo: true);
    expect(ctrl.removeTrack('v2', isVideo: true), isFalse);
    ctrl.renameTrack('v2', 'Bloqueada', isVideo: true);
    expect(ctrl.sequence.videoTracks[1].name, 'V2');

    // Desbloqueia V2 vazia e remove; reindexa e permite undo
    ctrl.toggleTrackLock('v2', isVideo: true);
    expect(ctrl.removeTrack('v2', isVideo: true), isTrue);
    expect(ctrl.sequence.videoTracks.length, 1);
    expect(ctrl.sequence.videoTracks[0].index, 0);

    // Rejeita remover a última faixa restante
    expect(ctrl.removeTrack('v1', isVideo: true), isFalse);

    ctrl.undo();
    expect(ctrl.sequence.videoTracks.length, 2);

    // Renomeia faixa desbloqueada e ignora nome vazio
    ctrl.renameTrack('v1', '  Câmera A  ', isVideo: true);
    expect(ctrl.sequence.videoTracks[0].name, 'Câmera A');
    ctrl.renameTrack('v1', '   ', isVideo: true);
    expect(ctrl.sequence.videoTracks[0].name, 'Câmera A');
  });

  test('R3: removeUnusedAssets remove apenas mídias não referenciadas na sequência ou composições', () {
    final ctrl = TimelineController();
    final usedSeq = MediaAsset(id: 'u_seq', type: MediaType.video, filePath: '/tmp/s.mp4', channels: 0, durationFrames: 40);
    final usedComp = MediaAsset(id: 'u_comp', type: MediaType.video, filePath: '/tmp/c.mp4', channels: 0, durationFrames: 40);
    final unused = MediaAsset(id: 'unused', type: MediaType.image, filePath: '/tmp/unused.png', durationFrames: 60);

    ctrl.registerAsset(usedSeq);
    ctrl.registerAsset(usedComp);
    ctrl.registerAsset(unused);

    ctrl.addAssetToTrack(usedComp, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);
    ctrl.selectClip(ctrl.sequence.videoTracks[0].clips.first.id);
    ctrl.createCompositionFromSelection(name: 'Comp');

    ctrl.addAssetToTrack(usedSeq, startFrame: 50, targetTrackId: 'v1', targetIsVideo: true);

    final removed = ctrl.removeUnusedAssets();
    expect(removed, 1);
    expect(ctrl.project.assets.any((a) => a.id == 'unused'), isFalse);
    expect(ctrl.project.assets.any((a) => a.id == 'u_seq'), isTrue);
    expect(ctrl.project.assets.any((a) => a.id == 'u_comp'), isTrue);

    expect(ctrl.removeUnusedAssets(), 0);

    ctrl.undo();
    expect(ctrl.project.assets.any((a) => a.id == 'unused'), isTrue);
  });

  test('setSequenceResolution altera resolução com suporte a Undo/Redo', () {
    final ctrl = TimelineController();
    expect(ctrl.sequence.width, 1920);
    expect(ctrl.sequence.height, 1080);

    ctrl.setSequenceResolution(1080, 1920);
    expect(ctrl.sequence.width, 1080);
    expect(ctrl.sequence.height, 1920);

    ctrl.setSequenceResolution(500, 500);
    expect(ctrl.sequence.width, 500);
    expect(ctrl.sequence.height, 500);

    ctrl.undo();
    expect(ctrl.sequence.width, 1080);
    expect(ctrl.sequence.height, 1920);

    ctrl.redo();
    expect(ctrl.sequence.width, 500);
    expect(ctrl.sequence.height, 500);
  });

  test('selectClipsFromFrame seleciona para frente ou para trás', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(
      id: 'v_sel',
      type: MediaType.video,
      filePath: '/tmp/v_sel.mp4',
      channels: 0,
      durationFrames: 30,
    );
    ctrl.registerAsset(asset);
    ctrl.addAssetToTrack(asset, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);
    ctrl.addAssetToTrack(asset, startFrame: 40, targetTrackId: 'v1', targetIsVideo: true);
    ctrl.addAssetToTrack(asset, startFrame: 80, targetTrackId: 'v1', targetIsVideo: true);

    final clips = ctrl.sequence.videoTracks[0].clips;
    expect(clips.length, 3);

    // Selecionar à frente a partir do frame 45 deve pegar clip 2 e clip 3
    ctrl.selectClipsFromFrame(45, backward: false);
    expect(ctrl.selectedClipIds, {clips[1].id, clips[2].id});

    // Selecionar atrás a partir do frame 45 deve pegar clip 1 e clip 2
    ctrl.selectClipsFromFrame(45, backward: true);
    expect(ctrl.selectedClipIds, {clips[0].id, clips[1].id});
  });

  test('addAssetRangeToTimeline insere trecho exato [inFrame, outFrame]', () {
    final ctrl = TimelineController();
    final asset = MediaAsset(
      id: 'v_rng',
      type: MediaType.video,
      filePath: '/tmp/v_rng.mp4',
      channels: 2,
      durationFrames: 120,
    );
    ctrl.registerAsset(asset);
    ctrl.addAssetRangeToTimeline(asset, startFrame: 10, inFrame: 25, outFrame: 75);

    final vClip = ctrl.sequence.videoTracks[0].clips.single;
    final aClip = ctrl.sequence.audioTracks[0].clips.single;
    expect(vClip.startFrame, 10);
    expect(vClip.endFrame, 60);
    expect(vClip.inFrame, 25);
    expect(vClip.outFrame, 75);
    expect(aClip.inFrame, 25);
    expect(aClip.outFrame, 75);
    expect(vClip.linkedClipId, aClip.id);
  });

  test('setPlayhead incrementa manualSeekSerial apenas para seek manual', () {
    final ctrl = TimelineController();
    final initialSerial = ctrl.manualSeekSerial;

    ctrl.setPlayhead(20, fromPlaybackTicker: true);
    expect(ctrl.manualSeekSerial, initialSerial);

    ctrl.setPlayhead(10, fromPlaybackTicker: false);
    expect(ctrl.manualSeekSerial, initialSerial + 1);
  });

  test('toggleLinkedSelection alterna seleção vinculada padrão', () {
    final ctrl = TimelineController();
    expect(ctrl.linkedSelectionEnabled, isTrue);
    ctrl.toggleLinkedSelection();
    expect(ctrl.linkedSelectionEnabled, isFalse);
    ctrl.toggleLinkedSelection();
    expect(ctrl.linkedSelectionEnabled, isTrue);
  });

  test('replaceClipWithAsset deixa espaço vazio quando o novo vídeo é menor', () {
    final ctrl = TimelineController();
    final longV = MediaAsset(
      id: 'v_long',
      type: MediaType.video,
      filePath: '/tmp/long.mp4',
      channels: 2,
      durationFrames: 100,
    );
    final nextV = MediaAsset(
      id: 'v_next',
      type: MediaType.video,
      filePath: '/tmp/next.mp4',
      channels: 2,
      durationFrames: 50,
    );
    final shortV = MediaAsset(
      id: 'v_short',
      type: MediaType.video,
      filePath: '/tmp/short.mp4',
      channels: 2,
      durationFrames: 40,
    );
    ctrl.registerAsset(longV);
    ctrl.registerAsset(nextV);
    ctrl.registerAsset(shortV);

    ctrl.addAssetToTrack(longV, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);
    ctrl.addAssetToTrack(nextV, startFrame: 100, targetTrackId: 'v1', targetIsVideo: true);
    final targetClip = ctrl.sequence.videoTracks[0].clips.first;

    ctrl.replaceClipWithAsset(targetClip.id, shortV);

    final vClips = ctrl.sequence.videoTracks[0].clips;
    final aClips = ctrl.sequence.audioTracks[0].clips;
    expect(vClips.length, 2);
    expect(vClips[0].assetId, 'v_short');
    expect(vClips[0].startFrame, 0);
    expect(vClips[0].endFrame, 40);
    // Clipe seguinte permanece na posição original, deixando lacuna de 40..100
    expect(vClips[1].assetId, 'v_next');
    expect(vClips[1].startFrame, 100);
    expect(vClips[1].endFrame, 150);
    expect(aClips[0].assetId, 'v_short');
    expect(aClips[0].endFrame, 40);
    expect(aClips[1].startFrame, 100);
  });

  test('replaceClipWithAsset empurra clipes à frente em todas as faixas quando o novo vídeo é maior', () {
    final ctrl = TimelineController();
    final shortV = MediaAsset(
      id: 'v_short',
      type: MediaType.video,
      filePath: '/tmp/short.mp4',
      channels: 0,
      durationFrames: 40,
    );
    final nextV = MediaAsset(
      id: 'v_next',
      type: MediaType.video,
      filePath: '/tmp/next.mp4',
      channels: 0,
      durationFrames: 30,
    );
    final extraA = MediaAsset(
      id: 'a_extra',
      type: MediaType.audio,
      filePath: '/tmp/extra.wav',
      channels: 2,
      durationFrames: 25,
    );
    final longV = MediaAsset(
      id: 'v_long',
      type: MediaType.video,
      filePath: '/tmp/long.mp4',
      channels: 2,
      durationFrames: 90,
    );
    ctrl.registerAsset(shortV);
    ctrl.registerAsset(nextV);
    ctrl.registerAsset(extraA);
    ctrl.registerAsset(longV);

    ctrl.addAssetToTrack(shortV, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);
    ctrl.addAssetToTrack(nextV, startFrame: 40, targetTrackId: 'v1', targetIsVideo: true);
    ctrl.addAssetToTrack(extraA, startFrame: 60, targetTrackId: 'a1', targetIsVideo: false);
    // Cria um clipe de áudio na posição 0..30 de A1 para forçar o novo áudio ir para uma faixa segura (A2)
    final bgA = MediaAsset(
      id: 'a_bg',
      type: MediaType.audio,
      filePath: '/tmp/bg.wav',
      channels: 2,
      durationFrames: 30,
    );
    ctrl.registerAsset(bgA);
    ctrl.addAssetToTrack(bgA, startFrame: 0, targetTrackId: 'a1', targetIsVideo: false);

    final targetClip = ctrl.sequence.videoTracks[0].clips.first;
    ctrl.replaceClipWithAsset(targetClip.id, longV);

    // delta = 90 - 40 = +50
    final vClips = ctrl.sequence.videoTracks[0].clips;
    expect(vClips[0].assetId, 'v_long');
    expect(vClips[0].startFrame, 0);
    expect(vClips[0].endFrame, 90);
    expect(vClips[1].assetId, 'v_next');
    expect(vClips[1].startFrame, 90);
    expect(vClips[1].endFrame, 120);

    // Clipe em A1 antes de oldEnd (0..30) não move; o após oldEnd (60..85) empurra +50 -> 110..135
    final a1Clips = ctrl.sequence.audioTracks[0].clips;
    expect(a1Clips[0].assetId, 'a_bg');
    expect(a1Clips[0].startFrame, 0);
    expect(a1Clips[1].assetId, 'a_extra');
    expect(a1Clips[1].startFrame, 110);
    expect(a1Clips[1].endFrame, 135);

    // Como A1 estava ocupada em 0..30, o áudio do vídeo substituto foi para uma nova faixa segura (A2)
    expect(ctrl.sequence.audioTracks.length, 2);
    final a2Clip = ctrl.sequence.audioTracks[1].clips.single;
    expect(a2Clip.assetId, 'v_long');
    expect(a2Clip.startFrame, 0);
    expect(a2Clip.endFrame, 90);
    expect(vClips[0].linkedClipId, a2Clip.id);
  });

  test('replaceClipWithAsset com videoOnly mantém o áudio existente intacto', () {
    final ctrl = TimelineController();
    final v1 = MediaAsset(
      id: 'v1',
      type: MediaType.video,
      filePath: '/tmp/v1.mp4',
      channels: 2,
      durationFrames: 60,
    );
    final v2 = MediaAsset(
      id: 'v2',
      type: MediaType.video,
      filePath: '/tmp/v2.mp4',
      channels: 2,
      durationFrames: 60,
    );
    ctrl.registerAsset(v1);
    ctrl.registerAsset(v2);

    ctrl.addAssetToTrack(v1, startFrame: 0, targetTrackId: 'v1', targetIsVideo: true);
    final targetClip = ctrl.sequence.videoTracks[0].clips.first;

    ctrl.replaceClipWithAsset(targetClip.id, v2, mode: MediaDragMode.videoOnly);

    final vClip = ctrl.sequence.videoTracks[0].clips.single;
    final aClip = ctrl.sequence.audioTracks[0].clips.single;
    expect(vClip.assetId, 'v2');
    expect(vClip.linkedClipId, isNull);
    expect(aClip.assetId, 'v1');
    expect(aClip.linkedClipId, isNull);
  });
}
