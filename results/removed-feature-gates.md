# Feature gates removed in Kubernetes 1.38

These 30 gates exist in v1.37.0 and are gone in v1.38.0-rc.1 (rc.0 has the same list). If a component config, a kubeadm `extraArgs` or a `--feature-gates` flag still names one, that component refuses to start with `unrecognized feature gate: <name>`.

Source: `test/compatibility_lifecycle/reference/versioned_feature_list.yaml` at both tags, diffed by name. The stage is the gate's last entry in that list in 1.37, which can be the release where it was locked rather than the one where it went GA.

| Gate | Stage in 1.37 |
| --- | --- |
| AggregatedDiscoveryRemoveBetaType | Deprecated since 1.35 |
| AllowOverwriteTerminationGracePeriodSeconds | Deprecated since 1.35 |
| CRDValidationRatcheting | GA since 1.33 |
| CustomResourceFieldSelectors | GA since 1.32 |
| DisableAllocatorDualWrite | GA since 1.35 |
| DynamicResourceAllocation | GA since 1.35 |
| ExecProbeTimeout | GA since 1.35 |
| InPlacePodVerticalScaling | GA since 1.35 |
| JobManagedBy | GA since 1.35 |
| KubeletTracing | GA since 1.34 |
| MatchLabelKeysInPodAffinity | GA since 1.33 |
| MultiCIDRServiceAllocator | GA since 1.34 |
| NFTablesProxyMode | GA since 1.33 |
| NodeSwap | GA since 1.34 |
| PodGroupPreemptionPolicy | Alpha since 1.37 |
| PodSchedulingReadiness | GA since 1.30 |
| PreferSameTrafficDistribution | GA since 1.35 |
| RecoverVolumeExpansionFailure | GA since 1.34 |
| RecursiveReadOnlyMounts | GA since 1.33 |
| RelaxedEnvironmentVariableValidation | GA since 1.34 |
| SeparateTaintEvictionController | GA since 1.34 |
| ServiceAccountTokenJTI | GA since 1.32 |
| ServiceAccountTokenNodeBinding | GA since 1.33 |
| ServiceAccountTokenNodeBindingValidation | GA since 1.32 |
| ServiceAccountTokenPodNodeInfo | GA since 1.32 |
| SupplementalGroupsPolicy | GA since 1.35 |
| SystemdWatchdog | GA since 1.35 |
| WinDSR | GA since 1.34 |
| WinOverlay | GA since 1.34 |
| WindowsHostNetwork | Deprecated since 1.33 |
