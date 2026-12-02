/// Interactive Open Bot Avatar rendering for Flutter.
library;

export 'src/avatar.dart';
export 'src/animator.dart'
    show
        AvatarAnimator,
        AvatarAnimationStep,
        avatarMoodProgress,
        avatarMoodTransitionDuration,
        settleAvatarMotionBlend;
export 'src/definition.dart'
    show AvatarDefinition, AvatarEyes, AvatarValidation, validateAvatar;
export 'src/examples.dart';
export 'src/follow.dart';
export 'src/marks.dart'
    show
        AvatarMark,
        AvatarMarkShape,
        AvatarMarkDefinition,
        AvatarMarkPart,
        AvatarMarkContext;
export 'src/motion.dart'
    show
        AvatarMood,
        AvatarMotion,
        AvatarMotionBlend,
        AvatarState,
        AvatarBehavior,
        AvatarStateDefinition,
        AvatarPose,
        AvatarStateContext,
        AvatarView,
        computeAvatarPose;
export 'src/render_image.dart' show renderAvatarImage;
export 'src/painter.dart'
    show
        AvatarAffineTransform,
        AvatarDrawCommand,
        AvatarEndLayer,
        AvatarLinearGradient,
        AvatarOpacityLayer,
        AvatarPathCommand,
        AvatarSceneEye,
        AvatarSceneFrame,
        AvatarVectorFrame,
        avatarExtent,
        buildAvatarFrame,
        buildAvatarSceneFrame,
        renderAvatarScene,
        renderAvatarSvg;
