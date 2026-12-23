// The few of KiCad's advanced settings that the copied code reads, with KiCad's defaults.
#pragma once
struct ADVANCED_CFG
{
    bool   m_EnableRouterDump = false;
    double m_MaxTangentAngleDeviation = 1.0;
    double m_MaxTrackLengthToKeep = 0.0005;
    int    m_PNSProcessClusterTimeout = 100;
    int    m_FollowBranchTimeout = 500;
    int    m_TriangulateSimplificationLevel = 50;
    int    m_TriangulateMinimumArea = 1000;
    bool   m_EnableCacheFriendlyFracture = true;
    bool   m_EnableFractureEdgeIndex = true;
    bool   m_TriangulateDelaunayRefine = true;

    static const ADVANCED_CFG& GetCfg()
    {
        static const ADVANCED_CFG cfg;
        return cfg;
    }
};
