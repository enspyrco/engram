import 'package:anthropic_sdk_dart/anthropic_sdk_dart.dart';

/// An [AnthropicClient] authenticated with [apiKey].
///
/// The SDK's own retries are off: `retryWithBackoff` is the one retry policy
/// for Anthropic calls, so a failing call is not retried twice over. Requests
/// use the legacy API version until forced tool choice on the current
/// default models has been checked against the 2026-10-21 version.
AnthropicClient anthropicClientWithKey(String apiKey) => AnthropicClient(
  config: AnthropicConfig(
    authProvider: ApiKeyProvider(apiKey),
    retryPolicy: const RetryPolicy(maxRetries: 0),
    apiVersion: AnthropicConfig.legacyApiVersion,
  ),
);

/// The input Claude passed to the tool named [toolName] in [response], or
/// null if it called no such tool.
Map<String, dynamic>? toolInputNamed(Message response, String toolName) {
  for (final block in response.toolUseBlocks) {
    if (block.name == toolName) return block.input;
  }
  return null;
}
