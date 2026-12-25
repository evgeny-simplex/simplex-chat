package chat.simplex.common.views.chat.group

import SectionBottomSpacer
import SectionDividerSpaced
import SectionItemView
import SectionTextFooter
import SectionView
import androidx.compose.desktop.ui.tooling.preview.Preview
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.material.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import chat.simplex.common.model.*
import chat.simplex.common.platform.*
import chat.simplex.common.ui.theme.*
import chat.simplex.common.views.chat.MemberDeliveryStatusView
import chat.simplex.common.views.chat.item.previewDate
import chat.simplex.common.views.helpers.*
import chat.simplex.res.*
import dev.icerock.moko.resources.ImageResource
import dev.icerock.moko.resources.compose.painterResource
import dev.icerock.moko.resources.compose.stringResource

@Composable
fun ChannelReportView(report: PublicGroupReport, reportAgain: () -> Unit, close: () -> Unit) {
  ModalView(close) {
    ColumnWithScrollBar {
      AppBarTitle(stringResource(MR.strings.you_reported_this_channel))
      SectionView(contentPadding = PaddingValues(horizontal = DEFAULT_PADDING)) {
        SectionItemView(padding = PaddingValues(horizontal = 0.dp)) {
          Text("${channelReportReasonText(report.reason)} · ${localTimestamp(report.sentAt)}")
        }
        report.relays.forEach { r ->
          MemberDeliveryStatusView(r.relayMember, reportRelayStatusIcon(r.status), statusInfo = null, sentViaProxy = null)
        }
      }
      if (report.reportAgain) {
        SectionTextFooter(stringResource(MR.strings.channel_report_not_received))
        SectionDividerSpaced(maxBottomPadding = false)
        SectionView {
          SectionItemView(reportAgain) {
            Text(stringResource(MR.strings.channel_report_again), color = MaterialTheme.colors.primary)
          }
        }
      } else {
        ReportStatusLegend()
      }
      SectionBottomSpacer()
    }
  }
}

@Composable
private fun reportRelayStatusIcon(status: ReportRelayStatus): Pair<ImageResource, Color>? = when (status) {
  ReportRelayStatus.New -> null
  ReportRelayStatus.Sent -> MR.images.ic_check_filled to MaterialTheme.colors.secondary
  ReportRelayStatus.Received -> MR.images.ic_double_check to MaterialTheme.colors.secondary
  ReportRelayStatus.Posted -> MR.images.ic_double_check to MaterialTheme.colors.primary
}

@Composable
private fun ReportStatusLegend() {
  val statuses = listOf(
    ReportRelayStatus.Sent to stringResource(MR.strings.channel_report_status_sent),
    ReportRelayStatus.Received to stringResource(MR.strings.channel_report_status_received),
    ReportRelayStatus.Posted to stringResource(MR.strings.channel_report_status_posted)
  )
  val text = buildAnnotatedString {
    statuses.forEachIndexed { i, (status, label) ->
      if (i > 0) append(" · ")
      appendInlineContent(status.name)
      append(" $label")
    }
  }
  val inlineContent = statuses.associate { (status, _) ->
    val (icon, color) = reportRelayStatusIcon(status)!!
    status.name to InlineTextContent(Placeholder(16.sp, 16.sp, PlaceholderVerticalAlign.TextCenter)) {
      Icon(painterResource(icon), null, tint = color)
    }
  }
  Text(
    text,
    Modifier.padding(start = DEFAULT_PADDING, end = DEFAULT_PADDING, top = DEFAULT_PADDING_HALF).fillMaxWidth(0.9F),
    color = MaterialTheme.colors.secondary,
    lineHeight = 18.sp,
    fontSize = 14.sp,
    inlineContent = inlineContent
  )
}

val previewChannelReport = PublicGroupReport(
  reason = ReportReason.Spam,
  text = "Repeated advertising posts.",
  sentAt = previewDate,
  relays = listOf(
    PublicGroupReportRelay(previewChannelRelayMembers[0], ReportRelayStatus.Posted),
    PublicGroupReportRelay(previewChannelRelayMembers[1], ReportRelayStatus.Received),
    PublicGroupReportRelay(previewChannelRelayMembers[2], ReportRelayStatus.Sent)
  ),
  reportAgain = false
)

@Preview
@Composable
fun PreviewChannelReportView() {
  SimpleXTheme {
    ChannelReportView(previewChannelReport, reportAgain = {}, close = {})
  }
}

@Preview
@Composable
fun PreviewChannelReportViewReportAgain() {
  val report = previewChannelReport.copy(
    relays = listOf(
      PublicGroupReportRelay(previewChannelRelayMembers[0], ReportRelayStatus.Sent),
      PublicGroupReportRelay(previewChannelRelayMembers[1], ReportRelayStatus.Sent),
      PublicGroupReportRelay(previewChannelRelayMembers[2], ReportRelayStatus.New)
    ),
    reportAgain = true
  )
  SimpleXTheme {
    ChannelReportView(report, reportAgain = {}, close = {})
  }
}
